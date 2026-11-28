//! Read-side projection of the persisted iOS history record. Variable-size object
//! lists stay in the original record; no object deserialization is needed for a preview.
use super::{Error, Result};
use serde::Serialize;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Envelope<'a> {
    stable_id: u32,
    stable_version: u32,
    global_id: Option<i64>,
    global_tags: u32,
    grouping_key: Option<i64>,
    group_stable_id: Option<u32>,
    local_tags: u32,
    thread_id: Option<i64>,
    flags: u32,
    tags: u32,
    forward: Option<Forward<'a>>,
    author_id: Option<i64>,
    text: &'a str,
    attribute_count: usize,
    embedded_media_count: usize,
    referenced_media_count: usize,
    custom_tag_count: usize,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Forward<'a> {
    author_id: Option<i64>,
    date: i32,
    source_id: Option<i64>,
    source_message: Option<super::NativeMessageId>,
    signature: Option<&'a str>,
    psa_type: Option<&'a str>,
    flags: i32,
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, length: usize) -> Result<&'a [u8]> {
        let (bytes, rest) = self.0.split_at_checked(length).ok_or(Error::Conflict)?;
        self.0 = rest;
        Ok(bytes)
    }
    fn word<const N: usize>(&mut self) -> Result<[u8; N]> {
        self.take(N)?.try_into().map_err(|_| Error::Conflict)
    }
    fn byte(&mut self) -> Result<u8> {
        Ok(self.word::<1>()?[0])
    }
    fn u32(&mut self) -> Result<u32> {
        self.word().map(u32::from_le_bytes)
    }
    fn i32(&mut self) -> Result<i32> {
        self.word().map(i32::from_le_bytes)
    }
    fn i64(&mut self) -> Result<i64> {
        self.word().map(i64::from_le_bytes)
    }
    fn length(&mut self) -> Result<usize> {
        usize::try_from(self.i32()?).map_err(|_| Error::Conflict)
    }
    fn block(&mut self) -> Result<&'a [u8]> {
        let len = self.length()?;
        self.take(len)
    }
    fn string(&mut self) -> Result<Option<&'a str>> {
        Ok(std::str::from_utf8(self.block()?).ok())
    }
    fn blocks(&mut self) -> Result<usize> {
        let count = self.length()?;
        if count > self.0.len() / 4 {
            return Err(Error::Conflict);
        }
        for _ in 0..count {
            self.block()?;
        }
        Ok(count)
    }
    fn forward(&mut self) -> Result<Option<Forward<'a>>> {
        let mask = self.byte()?;
        if mask == 0 {
            return Ok(None);
        }
        if mask & !0x3f != 0 {
            return Err(Error::Conflict);
        }
        let author = self.i64()?;
        Ok(Some(Forward {
            author_id: (author != 0).then_some(author),
            date: self.i32()?,
            source_id: (mask & 2 != 0).then(|| self.i64()).transpose()?,
            source_message: (mask & 4 != 0)
                .then(|| -> Result<_> {
                    Ok(super::NativeMessageId {
                        peer_id: self.i64()?,
                        namespace: self.i32()?,
                        id: self.i32()?,
                    })
                })
                .transpose()?,
            signature: (mask & 8 != 0)
                .then(|| self.string())
                .transpose()?
                .flatten(),
            psa_type: (mask & 16 != 0)
                .then(|| self.string())
                .transpose()?
                .flatten(),
            flags: (mask & 32 != 0)
                .then(|| self.i32())
                .transpose()?
                .unwrap_or_default(),
        }))
    }
}

pub(super) fn decode(bytes: &[u8]) -> Result<Envelope<'_>> {
    let mut input = Reader(bytes);
    if input.byte()? != 0 {
        return Err(Error::Conflict);
    }
    let stable_id = input.u32()?;
    let stable_version = input.u32()?;
    let mask = input.byte()?;
    if mask & !0x3f != 0 {
        return Err(Error::Conflict);
    }
    let mut envelope = Envelope {
        stable_id,
        stable_version,
        global_id: (mask & 1 != 0).then(|| input.i64()).transpose()?,
        global_tags: (mask & 2 != 0)
            .then(|| input.u32())
            .transpose()?
            .unwrap_or_default(),
        grouping_key: (mask & 4 != 0).then(|| input.i64()).transpose()?,
        group_stable_id: (mask & 8 != 0).then(|| input.u32()).transpose()?,
        local_tags: (mask & 16 != 0)
            .then(|| input.u32())
            .transpose()?
            .unwrap_or_default(),
        thread_id: (mask & 32 != 0).then(|| input.i64()).transpose()?,
        flags: input.u32()?,
        tags: input.u32()?,
        forward: input.forward()?,
        author_id: match input.byte()? {
            0 => None,
            1 => Some(input.i64()?),
            _ => return Err(Error::Conflict),
        },
        text: input.string()?.unwrap_or_default(),
        attribute_count: input.blocks()?,
        embedded_media_count: input.blocks()?,
        referenced_media_count: input.length()?,
        custom_tag_count: 0,
    };
    let media_bytes = envelope
        .referenced_media_count
        .checked_mul(12)
        .ok_or(Error::Conflict)?;
    input.take(media_bytes)?;
    // Older rows end immediately after their media references.
    if !input.0.is_empty() {
        envelope.custom_tag_count = input.blocks()?;
    }
    if !input.0.is_empty() {
        return Err(Error::Conflict);
    }
    Ok(envelope)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn block(bytes: &mut Vec<u8>, value: &[u8]) {
        bytes.extend((value.len() as i32).to_le_bytes());
        bytes.extend(value);
    }

    #[test]
    fn decodes_forwarded_text_and_all_optional_sections() {
        let mut bytes = vec![0];
        bytes.extend(42_u32.to_le_bytes());
        bytes.extend(8_u32.to_le_bytes());
        bytes.push(63);
        bytes.extend((-11_i64).to_le_bytes());
        bytes.extend(2_u32.to_le_bytes());
        bytes.extend(3_i64.to_le_bytes());
        bytes.extend(4_u32.to_le_bytes());
        bytes.extend(5_u32.to_le_bytes());
        bytes.extend(6_i64.to_le_bytes());
        bytes.extend(7_u32.to_le_bytes());
        bytes.extend(8_u32.to_le_bytes());
        bytes.push(63);
        bytes.extend(9_i64.to_le_bytes());
        bytes.extend(10_i32.to_le_bytes());
        bytes.extend(11_i64.to_le_bytes());
        bytes.extend(12_i64.to_le_bytes());
        bytes.extend((-13_i32).to_le_bytes());
        bytes.extend(14_i32.to_le_bytes());
        block(&mut bytes, "Автор".as_bytes());
        block(&mut bytes, b"notice");
        bytes.extend((-15_i32).to_le_bytes());
        bytes.push(1);
        bytes.extend((-16_i64).to_le_bytes());
        block(&mut bytes, "Сообщение 👋".as_bytes());
        for _ in 0..2 {
            bytes.extend(1_i32.to_le_bytes());
            block(&mut bytes, &[0xff, 0x00]);
        }
        bytes.extend(1_i32.to_le_bytes());
        bytes.extend(17_i32.to_le_bytes());
        bytes.extend(18_i64.to_le_bytes());
        let legacy_end = bytes.len();
        bytes.extend(2_i32.to_le_bytes());
        block(&mut bytes, b"one");
        block(&mut bytes, b"two");
        let record = decode(&bytes).unwrap();
        assert_eq!(
            (
                record.stable_id,
                record.thread_id,
                record.author_id,
                record.text
            ),
            (42, Some(6), Some(-16), "Сообщение 👋")
        );
        assert_eq!(
            (
                record.attribute_count,
                record.embedded_media_count,
                record.referenced_media_count,
                record.custom_tag_count
            ),
            (1, 1, 1, 2)
        );
        let f = record.forward.unwrap();
        assert_eq!(
            (
                f.signature,
                f.psa_type,
                f.source_message.unwrap().namespace,
                f.flags
            ),
            (Some("Автор"), Some("notice"), -13, -15)
        );
        assert_eq!(decode(&bytes[..legacy_end]).unwrap().custom_tag_count, 0);
        for len in (0..bytes.len()).filter(|n| *n != legacy_end) {
            assert!(
                decode(&bytes[..len]).is_err(),
                "partial envelope at byte {len}"
            );
        }
        bytes.push(12);
        assert!(decode(&bytes).is_err());
    }

    #[test]
    fn malformed_text_uses_display_fallback_without_changing_source_bytes() {
        let mut bytes = vec![0; 20];
        block(&mut bytes, &[0xff]);
        bytes.extend([0; 12]);
        let row = decode(&bytes).unwrap();
        assert_eq!(row.text, "");
        assert_eq!((row.global_tags, row.local_tags), (0, 0));
    }

    #[test]
    fn invalid_lengths_and_unknown_layouts_do_not_return_a_partial_preview() {
        // An unforwarded row with an empty text, no author and no objects.
        let row = vec![0; 36];
        assert_eq!(decode(&row).unwrap().text, "");
        for (offset, byte) in [
            (0, 1),
            (9, 64),
            (18, 128),
            (19, 2),
            (23, 255),
            (24, 255),
            (28, 255),
            (32, 255),
        ] {
            let mut invalid = row.clone();
            invalid[offset] = byte;
            assert!(decode(&invalid).is_err(), "offset {offset}");
        }
    }
}
