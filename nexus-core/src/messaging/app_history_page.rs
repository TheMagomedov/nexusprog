//! Cursor for the chronological index of the installed independent iOS message
//! cache. The existing SQLite connection supplies index values in one read.
//! A page crossing equal or missing sequences continues at the complete tuple.
use serde::{Deserialize, Serialize};
use std::cmp::Ordering;

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Key {
    #[serde(deserialize_with = "Option::<String>::deserialize")]
    sequence: Option<String>,
    created_bits: String,
    stable_id: String,
}

struct IndexValue<'a> {
    sequence: i64,
    created: f64,
    id: &'a [u8],
}

impl Key {
    fn index_value(&self) -> Option<IndexValue<'_>> {
        let sequence = match &self.sequence {
            None => i64::MAX,
            Some(raw) => {
                let value = raw.parse::<i64>().ok()?;
                if value.to_string() != *raw {
                    return None;
                }
                value
            }
        };
        // Decimal date formatting can round the exact SQLite REAL at a page boundary.
        if self.created_bits.len() != 16
            || !self
                .created_bits
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
        {
            return None;
        }
        let created = f64::from_bits(u64::from_str_radix(&self.created_bits, 16).ok()?);
        if !created.is_finite() || !valid_id(&self.stable_id) {
            return None;
        }
        Some(IndexValue {
            sequence,
            created: if created == 0.0 { 0.0 } else { created },
            id: self.stable_id.as_bytes(),
        })
    }
}
impl IndexValue<'_> {
    fn compare(&self, other: &Self) -> Ordering {
        // SQLite considers negative and positive zero equal and uses BINARY for stable_id.
        self.sequence
            .cmp(&other.sequence)
            .then_with(|| self.created.total_cmp(&other.created))
            .then_with(|| self.id.cmp(other.id))
    }
}
fn valid_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 4096 && !id.contains('\0')
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Cursor {
    account: String,
    chat: String,
    key: Key,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Request {
    account: String,
    chat: String,
    before: Option<Cursor>,
    limit: usize,
    keys: Vec<Key>,
}

#[derive(Serialize)]
pub struct Page {
    take: usize,
    next: Option<Cursor>,
}

pub fn page(request: Request) -> Option<Page> {
    let Request {
        account,
        chat,
        before,
        limit,
        keys,
    } = request;
    if !(1..=500).contains(&limit)
        || keys.len() > limit + 1
        || !valid_id(&account)
        || !valid_id(&chat)
    {
        return None;
    }
    let mut previous = match &before {
        Some(cursor) if cursor.account == account && cursor.chat == chat => {
            Some(cursor.key.index_value()?)
        }
        Some(_) => return None,
        None => None,
    };
    for key in &keys {
        let value = key.index_value()?;
        if previous
            .as_ref()
            .is_some_and(|last| last.compare(&value) != Ordering::Greater)
        {
            return None;
        }
        previous = Some(value);
    }
    let take = keys.len().min(limit);
    let next = (take < keys.len()).then(|| Cursor {
        account,
        chat,
        key: keys[take - 1].clone(),
    });
    Some(Page { take, next })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{Value, json};
    fn key(sequence: Option<i64>, created: f64, id: &str) -> Value {
        json!({"sequence":sequence.map(|n| n.to_string()),"created_bits":format!("{:016x}",created.to_bits()),"stable_id":id})
    }
    fn request(keys: Vec<Value>, limit: usize, before: Value) -> Value {
        json!({"account":"owner-a","chat":"chat-a","keys":keys,"before":before,"limit":limit})
    }
    fn run(req: Value) -> Option<Value> {
        page(serde_json::from_value(req).ok()?).map(|p| json!(p))
    }
    #[test]
    fn continues_with_exact_tuple_past_null_equal_and_large_sequences() {
        let time = 1_800_000_000.0f64;
        let next_float = f64::from_bits(time.to_bits() + 1);
        let all = [
            key(None, next_float, "1"),
            key(Some(i64::MAX), time, "é"),
            key(None, time, "e\u{301}"),
            key(Some(9_007_199_254_740_993), time, "b"),
            key(Some(9_007_199_254_740_993), time, "a"),
            key(Some(i64::MIN), -0.0, "z"),
        ];
        let first = run(request(all[..3].to_vec(), 2, Value::Null)).unwrap();
        assert_eq!(first["take"], 2);
        assert_eq!(first["next"]["key"], all[1]);
        let second = run(request(all[2..5].to_vec(), 2, first["next"].clone())).unwrap();
        assert_eq!(second["next"]["key"], all[3]);
        assert_eq!(
            run(request(all[4..].to_vec(), 2, second["next"].clone())).unwrap(),
            json!({"next":null,"take":2})
        );
        assert_eq!(
            run(request(vec![], 1, Value::Null)).unwrap(),
            json!({"next":null,"take":0})
        );
    }
    #[test]
    fn rejects_foreign_and_overlapping_boundaries_and_malformed_lookahead() {
        let a = key(None, 0.0, "a");
        let b = key(Some(2), -1.0, "b");
        let p = run(request(vec![a.clone(), b.clone()], 1, Value::Null)).unwrap();
        let cursor = p["next"].clone();
        for field in ["account", "chat"] {
            let mut foreign = cursor.clone();
            foreign[field] = json!("elsewhere");
            assert!(run(request(vec![], 1, foreign)).is_none());
        }
        for invalid in [vec![a.clone()], vec![b.clone(), a.clone()]] {
            assert!(run(request(invalid, 2, cursor.clone())).is_none());
        }
        assert!(
            run(request(
                vec![a.clone(), key(Some(i64::MAX), -0.0, "a")],
                1,
                Value::Null
            ))
            .is_none()
        );
        for (field, v) in [
            ("sequence", json!("02")),
            ("sequence", json!(2)),
            ("sequence", json!("9223372036854775808")),
            ("created_bits", json!("7ff8000000000000")),
            ("created_bits", json!("7ff0000000000000")),
            ("created_bits", json!("xyz")),
            ("stable_id", json!("")),
            ("stable_id", json!("nul\0id")),
        ] {
            let mut invalid = b.clone();
            invalid[field] = v;
            assert!(run(request(vec![a.clone(), invalid], 1, Value::Null)).is_none());
        }
        for limit in [0, 501] {
            assert!(run(request(vec![], limit, Value::Null)).is_none());
        }
        let mut missing = b.clone();
        missing.as_object_mut().unwrap().remove("sequence");
        assert!(run(request(vec![missing], 1, Value::Null)).is_none());
        assert!(
            run(request(
                vec![a.clone(), b.clone(), key(Some(1), 0.0, "c")],
                1,
                Value::Null
            ))
            .is_none()
        );
    }
}
