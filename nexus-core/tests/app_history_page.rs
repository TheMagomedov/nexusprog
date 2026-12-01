//! Exercise the wire cursor against the same SQLite ordering as the installed app.
use nexus_core::messaging::app_history_page::{Request, page};
use rusqlite::{Connection, params};
use serde_json::{Value, json};
use std::collections::BTreeSet;

fn select(db: &Connection, before: &Value, size: usize) -> (Vec<String>, Value) {
    let sql = |continued| {
        format!("SELECT sequence,created_at,stable_id FROM messages WHERE account_id=?1 AND chat_id=?2 {}
        ORDER BY COALESCE(sequence, 9223372036854775807) DESC, created_at DESC, stable_id COLLATE BINARY DESC LIMIT ?6",
        if continued {"AND (COALESCE(sequence,9223372036854775807),created_at,stable_id COLLATE BINARY)<(?3,?4,?5)"} else {""})
    };
    let key = &before["key"];
    let seq = key["sequence"]
        .as_str()
        .map(|n| n.parse::<i64>().unwrap())
        .unwrap_or(i64::MAX);
    let at = key["created_bits"]
        .as_str()
        .map(|s| f64::from_bits(u64::from_str_radix(s, 16).unwrap()))
        .unwrap_or(0.0);
    let mut statement = db.prepare(&sql(!before.is_null())).unwrap();
    let rows: Vec<Value> = statement.query_map(params!["a","chat",seq,at,key["stable_id"].as_str().unwrap_or(""),(size+1) as i64],|r|{
        let seq:Option<i64>=r.get(0)?; let time:f64=r.get(1)?; let id:String=r.get(2)?;
        Ok(json!({"sequence":seq.map(|v|v.to_string()),"created_bits":format!("{:016x}",time.to_bits()),"stable_id":id}))
    }).unwrap().collect::<Result<_,_>>().unwrap();
    let req: Request = serde_json::from_value(
        json!({"account":"a","chat":"chat","keys":rows,"before":before,"limit":size}),
    )
    .unwrap();
    let result = json!(page(req).unwrap());
    let consumed = rows
        .iter()
        .take(result["take"].as_u64().unwrap() as usize)
        .map(|row| row["stable_id"].as_str().unwrap().to_owned())
        .collect();
    (consumed, result["next"].clone())
}

#[test]
fn existing_cache_with_more_than_two_pages_of_unsequenced_rows_visits_every_id_once() {
    let db = Connection::open_in_memory().unwrap();
    db.execute_batch("CREATE TABLE messages(account_id TEXT,chat_id TEXT,sequence INTEGER,created_at REAL,stable_id TEXT);
        CREATE INDEX msg_page ON messages(account_id,chat_id,COALESCE(sequence,9223372036854775807) DESC,created_at DESC,stable_id DESC);").unwrap();
    let mut expected = BTreeSet::new();
    for i in 0..655 {
        let seq = if i < 430 {
            None
        } else if i < 490 {
            Some(i64::MAX)
        } else {
            Some(9007199254740993)
        };
        let id = match i {
            0 => "é".to_owned(),
            1 => "e\u{301}".to_owned(),
            _ => format!("row-{i}"),
        };
        db.execute(
            "INSERT INTO messages VALUES('a','chat',?1,?2,?3)",
            params![seq, 12.25 + (i % 3) as f64, id],
        )
        .unwrap();
        expected.insert(id);
    }
    db.execute(
        "INSERT INTO messages VALUES('other','chat',null,12,'foreign')",
        [],
    )
    .unwrap();
    db.execute(
        "INSERT INTO messages VALUES('a','other',null,12,'wrong-chat')",
        [],
    )
    .unwrap();
    let mut seen = BTreeSet::new();
    let mut before = Value::Null;
    let mut pages = 0;
    loop {
        let (actual, next) = select(&db, &before, 100);
        for id in actual {
            assert!(seen.insert(id));
        }
        pages += 1;
        if next.is_null() {
            break;
        }
        before = next;
        assert!(pages < 8);
    }
    assert_eq!(pages, 7);
    assert_eq!(seen, expected);
}
