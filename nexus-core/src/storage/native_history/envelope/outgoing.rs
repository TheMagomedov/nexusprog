//! Fields of a registered outgoing delivery attribute. A nested media reference,
//! an unfamiliar field, or an ambiguous encoding leaves this object with its raw reader.
use super::{Blocks, Reader};
use serde::Serialize;

const OUTGOING_TYPE_HASH: u32 = 0xc0eb89dc;
const MAX_COLLECTIONS: usize = 32;

#[derive(Serialize)]
pub(super) struct CollectionId {
    namespace: i32,
    id: i64,
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct OutgoingAttribute {
    index: usize,
    unique_id: i64,
    flags: i32,
    acknowledged: bool,
    correlation_id: Option<i64>,
    collections: Vec<CollectionId>,
}

impl OutgoingAttribute {
    fn decode(index: usize, bytes: &[u8]) -> Option<Self> {
        let mut root = Reader(bytes);
        if root.take(3).ok()? != [1, b'_', 5] || root.u32().ok()? != OUTGOING_TYPE_HASH {
            return None;
        }
        let mut fields = Reader(root.block().ok()?);
        if !root.0.is_empty() {
            return None;
        }
        let mut result = Self {
            index,
            ..Self::default()
        };
        let mut seen = 0_u8;
        while !fields.0.is_empty() {
            let len = usize::from(fields.byte().ok()?);
            let key = fields.take(len).ok()?;
            let kind = fields.byte().ok()?;
            let bit = match (key, kind) {
                (b"u", 1) => {
                    result.unique_id = fields.i64().ok()?;
                    1
                }
                (b"f", 0) => {
                    result.flags = fields.i32().ok()?;
                    2
                }
                (b"ack", 0) => {
                    result.acknowledged = fields.i32().ok()? != 0;
                    4
                }
                (b"cid", 1) => {
                    result.correlation_id = Some(fields.i64().ok()?);
                    8
                }
                (b"cid", 11) => 8,
                (b"bubbleUpEmojiOrStickersets", 10) => {
                    let mut array = Reader(fields.block().ok()?);
                    let count = array.length().ok()?;
                    if count > MAX_COLLECTIONS || array.0.len() != count * 12 {
                        return None;
                    }
                    for _ in 0..count {
                        result.collections.push(CollectionId {
                            namespace: array.i32().ok()?,
                            id: array.i64().ok()?,
                        });
                    }
                    16
                }
                (b"partialReference", 11) => 32,
                _ => return None,
            };
            if seen & bit != 0 {
                return None;
            }
            seen |= bit;
        }
        Some(result)
    }
}

pub(super) fn sole_nonce(list: &Blocks<'_>) -> Option<i64> {
    if list.count != 1 {
        return None;
    }
    Some(first(list)?.unique_id)
}

// An outgoing message normally has one delivery attribute. Project at most one
// and preserve the order and source bytes of all other attributes, including duplicates.
pub(super) fn first(list: &Blocks<'_>) -> Option<OutgoingAttribute> {
    let mut blocks = Reader(list.data);
    for index in 0..list.count {
        if let Some(info) = OutgoingAttribute::decode(index, blocks.block().ok()?) {
            return Some(info);
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn field(key: &[u8], kind: u8, data: &[u8]) -> Vec<u8> {
        [
            vec![key.len() as u8],
            key.to_vec(),
            vec![kind],
            data.to_vec(),
        ]
        .concat()
    }
    fn block(bytes: &[u8]) -> Vec<u8> {
        [(bytes.len() as i32).to_le_bytes().as_slice(), bytes].concat()
    }
    fn root(fields: &[Vec<u8>]) -> Vec<u8> {
        [
            [1, b'_', 5].as_slice(),
            &OUTGOING_TYPE_HASH.to_le_bytes(),
            &block(&fields.concat()),
        ]
        .concat()
    }
    #[test]
    fn renders_signed_fields_reordered_keys_missing_defaults_and_collection_order() {
        let ids = [(-1_i32, i64::MIN), (i32::MIN, i64::MAX), (-1, i64::MIN)];
        let mut collections = (ids.len() as i32).to_le_bytes().to_vec();
        for (namespace, id) in ids {
            collections.extend(namespace.to_le_bytes());
            collections.extend(id.to_le_bytes());
        }
        let bytes = root(&[
            field(b"bubbleUpEmojiOrStickersets", 10, &block(&collections)),
            field(b"cid", 1, &0_i64.to_le_bytes()),
            field(b"partialReference", 11, &[]),
            field(b"ack", 0, &(-9_i32).to_le_bytes()),
            field(b"f", 0, &i32::MIN.to_le_bytes()),
            field(b"u", 1, &i64::MIN.to_le_bytes()),
        ]);
        let result = OutgoingAttribute::decode(2, &bytes).unwrap();
        assert_eq!(
            (
                result.index,
                result.unique_id,
                result.flags,
                result.acknowledged,
                result.correlation_id
            ),
            (2, i64::MIN, i32::MIN, true, Some(0))
        );
        assert_eq!(
            result
                .collections
                .iter()
                .map(|v| (v.namespace, v.id))
                .collect::<Vec<_>>(),
            ids
        );
        let empty = OutgoingAttribute::decode(0, &root(&[])).unwrap();
        assert_eq!(
            (
                empty.unique_id,
                empty.flags,
                empty.acknowledged,
                empty.correlation_id
            ),
            (0, 0, false, None)
        );
        assert!(empty.collections.is_empty());
        assert!(
            OutgoingAttribute::decode(0, &root(&[field(b"cid", 11, &[])]))
                .unwrap()
                .correlation_id
                .is_none()
        );
    }

    #[test]
    fn unknown_nested_or_ambiguous_values_preserve_raw_and_do_not_swallow_the_next_attribute() {
        let valid = root(&[field(b"u", 1, &i64::MAX.to_le_bytes())]);
        for end in 0..valid.len() {
            assert!(OutgoingAttribute::decode(0, &valid[..end]).is_none());
        }
        let mut negative_len = valid.clone();
        negative_len[7..11].copy_from_slice(&(-1_i32).to_le_bytes());
        let mut other_type = valid.clone();
        other_type[3] ^= 1;
        let mut suffix = valid.clone();
        suffix.push(0);
        let mut too_many = 33_i32.to_le_bytes().to_vec();
        too_many.resize(4 + 33 * 12, 0);
        for unsupported in [
            other_type,
            negative_len,
            suffix,
            root(&[
                field(b"cid", 11, &[]),
                field(b"cid", 1, &7_i64.to_le_bytes()),
            ]),
            root(&[field(b"u", 0, &7_i32.to_le_bytes())]),
            root(&[field(b"partialReference", 5, &[3, 0, 0, 0, 0, 0, 0, 0])]),
            root(&[field(b"unknown", 0, &7_i32.to_le_bytes())]),
            root(&[field(
                b"bubbleUpEmojiOrStickersets",
                10,
                &block(&(-1_i32).to_le_bytes()),
            )]),
            root(&[field(
                b"bubbleUpEmojiOrStickersets",
                10,
                &block(&1_i32.to_le_bytes()),
            )]),
            root(&[field(
                b"bubbleUpEmojiOrStickersets",
                10,
                &block(&[0, 0, 0, 0, 23]),
            )]),
            root(&[field(b"bubbleUpEmojiOrStickersets", 10, &block(&too_many))]),
        ] {
            assert!(OutgoingAttribute::decode(0, &unsupported).is_none());
            let data = [block(&unsupported), block(&valid), block(&valid)].concat();
            let list = Blocks {
                count: 3,
                data: &data,
                framed: &[],
            };
            let projected = first(&list).unwrap();
            assert_eq!((projected.index, projected.unique_id), (1, i64::MAX));
            assert_eq!(list.at(0).unwrap(), Some(unsupported.as_slice()));
            assert_eq!(list.at(2).unwrap(), Some(valid.as_slice()));
        }
    }
}
