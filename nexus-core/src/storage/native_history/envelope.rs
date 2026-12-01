//! Read-side projection of the persisted iOS history record. Variable-size object
//! lists stay in the original record; no object deserialization is needed for a preview.
mod outgoing;

use super::{Error, NativeMediaId, NativeMessageId, NativeMessageObjectSection, Result};
use serde::Serialize;
use serde_json::{Value, json};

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
    fn blocks(&mut self) -> Result<Blocks<'a>> {
        let framed = self.0;
        let count = self.length()?;
        let start = self.0;
        if count > start.len() / 4 {
            return Err(Error::Conflict);
        }
        for _ in 0..count {
            self.block()?;
        }
        Ok(Blocks {
            count,
            framed: &framed[..framed.len() - self.0.len()],
            data: &start[..start.len() - self.0.len()],
        })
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

#[derive(Default)]
struct Blocks<'a> {
    count: usize,
    framed: &'a [u8],
    data: &'a [u8],
}

impl Blocks<'_> {
    fn at(&self, index: usize) -> Result<Option<&[u8]>> {
        if index >= self.count {
            return Ok(None);
        }
        let mut input = Reader(self.data);
        for _ in 0..index {
            input.block()?;
        }
        Ok(Some(input.block()?))
    }
}

struct Sections<'a> {
    attributes: Blocks<'a>,
    embedded: Blocks<'a>,
    references: &'a [u8],
    custom: Blocks<'a>,
}

pub(super) fn decode(bytes: &[u8]) -> Result<Envelope<'_>> {
    Ok(parse(bytes)?.0)
}

pub(super) fn read_object(
    bytes: &[u8],
    section: NativeMessageObjectSection,
    index: usize,
) -> Result<Option<Value>> {
    let (_, sections) = parse(bytes)?;
    let data = match section {
        NativeMessageObjectSection::Attribute => sections.attributes.at(index)?,
        NativeMessageObjectSection::EmbeddedMedia => sections.embedded.at(index)?,
        NativeMessageObjectSection::CustomTag => sections.custom.at(index)?,
        NativeMessageObjectSection::ReferencedMedia => {
            let Some(record) = sections.references.chunks_exact(12).nth(index) else {
                return Ok(None);
            };
            let mut reference = Reader(record);
            return Ok(Some(json!(NativeMediaId {
                namespace: reference.i32()?,
                id: reference.i64()?
            })));
        }
    };
    Ok(data.map(|bytes| json!({"bytesBase64": super::encode_base64(bytes)})))
}

/// Decode the table entry and its root-object framing. The media type hash and
/// field payload remain opaque, including for types unknown to this version.
pub(super) fn decode_media(bytes: &[u8]) -> Result<Value> {
    let mut input = Reader(bytes);
    let media = match input.byte()? {
        0 => {
            let object = input.block()?;
            let mut root = Reader(object);
            if root.take(3)? != [1, b'_', 5] {
                return Err(Error::Conflict);
            }
            let _type_hash = root.i32()?;
            root.block()?;
            if !root.0.is_empty() {
                return Err(Error::Conflict);
            }
            json!({"kind": "direct", "bytesBase64": super::encode_base64(object),
                   "referenceCount": input.i32()?})
        }
        1 => {
            let id = NativeMessageId {
                peer_id: input.i64()?,
                namespace: input.i32()?,
                id: input.i32()?,
            };
            json!({"kind": "messageReference", "messageID": id, "timestamp": input.i32()?})
        }
        _ => return Err(Error::Conflict),
    };
    if !input.0.is_empty() {
        return Err(Error::Conflict);
    }
    Ok(media)
}

fn parse(bytes: &[u8]) -> Result<(Envelope<'_>, Sections<'_>)> {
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
    let global_id = (mask & 1 != 0).then(|| input.i64()).transpose()?;
    let global_tags = (mask & 2 != 0)
        .then(|| input.u32())
        .transpose()?
        .unwrap_or_default();
    let grouping_key = (mask & 4 != 0).then(|| input.i64()).transpose()?;
    let group_stable_id = (mask & 8 != 0).then(|| input.u32()).transpose()?;
    let local_tags = (mask & 16 != 0)
        .then(|| input.u32())
        .transpose()?
        .unwrap_or_default();
    let thread_id = (mask & 32 != 0).then(|| input.i64()).transpose()?;
    let flags = input.u32()?;
    let tags = input.u32()?;
    let forward = input.forward()?;
    let author_id = match input.byte()? {
        0 => None,
        1 => Some(input.i64()?),
        _ => return Err(Error::Conflict),
    };
    let text = input.string()?.unwrap_or_default();
    let attributes = input.blocks()?;
    let embedded = input.blocks()?;
    let reference_count = input.length()?;
    let references = input.take(reference_count.checked_mul(12).ok_or(Error::Conflict)?)?;
    // Older rows end immediately after their media references.
    let custom = if input.0.is_empty() {
        Blocks::default()
    } else {
        input.blocks()?
    };
    if !input.0.is_empty() {
        return Err(Error::Conflict);
    }
    Ok((
        Envelope {
            stable_id,
            stable_version,
            global_id,
            global_tags,
            grouping_key,
            group_stable_id,
            local_tags,
            thread_id,
            flags,
            tags,
            forward,
            author_id,
            text,
            attribute_count: attributes.count,
            embedded_media_count: embedded.count,
            referenced_media_count: reference_count,
            custom_tag_count: custom.count,
        },
        Sections {
            attributes,
            embedded,
            references,
            custom,
        },
    ))
}

/// Only an ordinary outgoing text with one independently decoded delivery
/// attribute can contribute a nonce witness. Preserve more complex records.
pub(super) fn pending_text_nonces(bytes: &[u8]) -> Option<super::TextDeliveryIdentity> {
    let (message, sections) = parse(bytes).ok()?;
    if message.text.is_empty()
        || message.forward.is_some()
        || message.grouping_key.is_some()
        || message.group_stable_id.is_some()
        || message.thread_id.is_some()
        || message.embedded_media_count != 0
        || message.referenced_media_count != 0
        || message.custom_tag_count != 0
    {
        return None;
    }
    let attribute = if sections.attributes.count == 0 {
        None
    } else {
        Some(outgoing::sole_nonce(&sections.attributes)?)
    };
    Some(super::TextDeliveryIdentity {
        global: message.global_id,
        attribute,
    })
}

/// Fixed-size metadata for a plain message whose complete object lists are empty.
/// The text stays in its source row, including control characters that expand in JSON.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct PlainMessage {
    stable_id: u32,
    stable_version: u32,
    flags: u32,
    tags: u32,
    global_tags: u32,
    local_tags: u32,
    author_id: Option<i64>,
    text_offset: usize,
    text_length: usize,
}

pub(super) fn plain_message(bytes: &[u8]) -> Option<PlainMessage> {
    let body = decode(bytes).ok()?;
    if body.global_id.is_some()
        || body.grouping_key.is_some()
        || body.group_stable_id.is_some()
        || body.thread_id.is_some()
        || body.forward.is_some()
        || body.attribute_count != 0
        || body.embedded_media_count != 0
        || body.referenced_media_count != 0
        || body.custom_tag_count != 0
    {
        return None;
    }
    header(bytes, &body)
}

/// Byte windows, rather than projected strings or objects, keep response size
/// independent of the amount of escaped text or the size of an attachment.
#[derive(Serialize)]
struct ByteWindow {
    offset: usize,
    length: usize,
}

impl ByteWindow {
    fn of(source: &[u8], part: &[u8]) -> Option<Self> {
        let offset = if part.is_empty() {
            0
        } else {
            (part.as_ptr() as usize).checked_sub(source.as_ptr() as usize)?
        };
        if offset.checked_add(part.len())? > source.len() {
            return None;
        }
        Some(Self {
            offset,
            length: part.len(),
        })
    }
}

fn header(bytes: &[u8], body: &Envelope<'_>) -> Option<PlainMessage> {
    let text = ByteWindow::of(bytes, body.text.as_bytes())?;
    Some(PlainMessage {
        stable_id: body.stable_id,
        stable_version: body.stable_version,
        flags: body.flags,
        tags: body.tags,
        global_tags: body.global_tags,
        local_tags: body.local_tags,
        author_id: body.author_id,
        text_offset: text.offset,
        text_length: text.length,
    })
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ForwardLayout {
    author_id: Option<i64>,
    date: i32,
    source_id: Option<i64>,
    source_message: Option<NativeMessageId>,
    signature: Option<ByteWindow>,
    psa_type: Option<ByteWindow>,
    flags: i32,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct MessageLayout {
    #[serde(flatten)]
    header: PlainMessage,
    global_id: Option<i64>,
    grouping_key: Option<i64>,
    group_stable_id: Option<u32>,
    thread_id: Option<i64>,
    forward: Option<ForwardLayout>,
    attributes: ByteWindow,
    #[serde(skip_serializing_if = "Option::is_none")]
    outgoing_attribute: Option<outgoing::OutgoingAttribute>,
    embedded_media: ByteWindow,
    referenced_media: Vec<NativeMediaId>,
    custom_tags: Vec<ByteWindow>,
}

pub(super) fn message_layout(bytes: &[u8]) -> Option<MessageLayout> {
    let (body, sections) = parse(bytes).ok()?;
    // Bound metadata growth per cached message. The complete raw row remains
    // available when a message carries more separately materialized entries.
    if body.referenced_media_count + body.custom_tag_count > 64 {
        return None;
    }
    let mut references = Reader(sections.references);
    let mut referenced_media = Vec::with_capacity(body.referenced_media_count);
    while !references.0.is_empty() {
        referenced_media.push(NativeMediaId {
            namespace: references.i32().ok()?,
            id: references.i64().ok()?,
        });
    }
    let mut tags = Reader(sections.custom.data);
    let mut custom_tags = Vec::with_capacity(body.custom_tag_count);
    for _ in 0..body.custom_tag_count {
        custom_tags.push(ByteWindow::of(bytes, tags.block().ok()?)?);
    }
    let header = header(bytes, &body)?;
    let forward = body.forward.map(|f| ForwardLayout {
        author_id: f.author_id,
        date: f.date,
        source_id: f.source_id,
        source_message: f.source_message,
        signature: f
            .signature
            .and_then(|s| ByteWindow::of(bytes, s.as_bytes())),
        psa_type: f.psa_type.and_then(|s| ByteWindow::of(bytes, s.as_bytes())),
        flags: f.flags,
    });
    Some(MessageLayout {
        header,
        global_id: body.global_id,
        grouping_key: body.grouping_key,
        group_stable_id: body.group_stable_id,
        thread_id: body.thread_id,
        forward,
        attributes: ByteWindow::of(bytes, sections.attributes.framed)?,
        outgoing_attribute: outgoing::first(&sections.attributes),
        embedded_media: ByteWindow::of(bytes, sections.embedded.framed)?,
        referenced_media,
        custom_tags,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn block(bytes: &mut Vec<u8>, value: &[u8]) {
        bytes.extend((value.len() as i32).to_le_bytes());
        bytes.extend(value);
    }

    #[test]
    fn plain_projection_borrows_utf8_and_excludes_any_opaque_object() {
        for text in [&b""[..], "Привет 👋".as_bytes(), &[0, 10, 34, 92], &[0xff]] {
            let mut frame = vec![0; 20]; // Type, stable IDs, metadata flags, tags, forward and author flags.
            block(&mut frame, text);
            let attributes = frame.len();
            frame.extend([0; 12]);
            let plain = plain_message(&frame).unwrap();
            let word = &frame[plain.text_offset..plain.text_offset + plain.text_length];
            assert_eq!(
                word,
                std::str::from_utf8(text).unwrap_or_default().as_bytes()
            );
            frame.splice(attributes..attributes + 4, [1, 0, 0, 0, 0, 0, 0, 0]);
            assert!(decode(&frame).is_ok());
            assert!(plain_message(&frame).is_none());
        }
    }

    #[test]
    fn layouts_bound_materialized_media_and_tags_without_restricting_opaque_objects() {
        let mut bytes = vec![0; 24]; // basic header and zero text length
        bytes.extend(80_i32.to_le_bytes());
        for _ in 0..80 {
            block(&mut bytes, b"opaque future type");
        }
        bytes.extend([0; 4]); // embedded media
        bytes.extend(64_i32.to_le_bytes());
        for i in 0_i64..64 {
            bytes.extend((-2_i32).to_le_bytes());
            bytes.extend(i.to_le_bytes());
        }
        assert_eq!(message_layout(&bytes).unwrap().referenced_media.len(), 64);
        bytes.extend(1_i32.to_le_bytes());
        block(&mut bytes, b"tag");
        assert!(decode(&bytes).is_ok() && message_layout(&bytes).is_none());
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
        assert!(plain_message(&bytes).is_none());
        let layout = message_layout(&bytes).unwrap();
        let span = |w: &ByteWindow| &bytes[w.offset..w.offset + w.length];
        assert_eq!(span(&layout.attributes), &[1, 0, 0, 0, 2, 0, 0, 0, 255, 0]);
        assert_eq!(span(&layout.embedded_media), span(&layout.attributes));
        assert_eq!(
            layout.referenced_media,
            [NativeMediaId {
                namespace: 17,
                id: 18
            }]
        );
        assert_eq!(
            layout.custom_tags.iter().map(span).collect::<Vec<_>>(),
            [b"one", b"two"]
        );
        assert_eq!(
            (
                layout.global_id,
                layout.grouping_key,
                layout.group_stable_id,
                layout.thread_id
            ),
            (Some(-11), Some(3), Some(4), Some(6))
        );
        let forward = layout.forward.unwrap();
        assert_eq!(
            span(forward.signature.as_ref().unwrap()),
            "Автор".as_bytes()
        );
        assert_eq!(span(forward.psa_type.as_ref().unwrap()), b"notice");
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
    fn object_lookup_preserves_order_empty_objects_and_signed_media_identifiers() {
        use NativeMessageObjectSection::*;
        let mut bytes = vec![0; 24];
        for objects in [&[b"a".as_slice(), b""][..], &[b"embedded".as_slice()][..]] {
            bytes.extend((objects.len() as i32).to_le_bytes());
            for data in objects {
                block(&mut bytes, data);
            }
        }
        bytes.extend(1_i32.to_le_bytes());
        bytes.extend(i32::MIN.to_le_bytes());
        bytes.extend(i64::MAX.to_le_bytes());
        let old_end = bytes.len();
        bytes.extend(1_i32.to_le_bytes());
        block(&mut bytes, &[0xfb, 0xff]);
        for (section, index, expected) in [
            (Attribute, 0, json!({"bytesBase64":"YQ=="})),
            (Attribute, 1, json!({"bytesBase64":""})),
            (EmbeddedMedia, 0, json!({"bytesBase64":"ZW1iZWRkZWQ="})),
            (
                ReferencedMedia,
                0,
                json!({"namespace": i32::MIN, "id": i64::MAX}),
            ),
            (CustomTag, 0, json!({"bytesBase64":"+/8="})),
        ] {
            assert_eq!(read_object(&bytes, section, index).unwrap(), Some(expected));
            assert!(read_object(&bytes, section, usize::MAX).unwrap().is_none());
        }
        assert_eq!(read_object(&bytes[..old_end], CustomTag, 0).unwrap(), None);
        // Even an earlier valid object must not be exposed from a corrupt row.
        bytes.pop();
        assert!(read_object(&bytes, Attribute, 0).is_err());
    }

    #[test]
    fn media_entries_require_complete_framing_and_keep_unknown_class_bytes() {
        let mut object = vec![1, b'_', 5];
        object.extend(i32::MIN.to_le_bytes());
        block(&mut object, &[255, 0, 128]);
        let mut direct = vec![0];
        block(&mut direct, &object);
        direct.extend(i32::MIN.to_le_bytes());
        assert_eq!(
            decode_media(&direct).unwrap(),
            json!({"kind": "direct", "referenceCount": i32::MIN, "bytesBase64": super::super::encode_base64(&object)})
        );
        let mut reference = vec![1];
        reference.extend(i64::MIN.to_le_bytes());
        reference.extend(i32::MAX.to_le_bytes());
        reference.extend((-1i32).to_le_bytes());
        reference.extend(i32::MIN.to_le_bytes());
        assert_eq!(
            decode_media(&reference).unwrap(),
            json!({"kind":"messageReference","messageID":{"peerID":i64::MIN,"namespace":i32::MAX,"id":-1},"timestamp":i32::MIN})
        );
        for valid in [&direct, &reference] {
            for n in 0..valid.len() {
                assert!(matches!(decode_media(&valid[..n]), Err(Error::Conflict)));
            }
            let mut trailing = valid.clone();
            trailing.push(0);
            assert!(matches!(decode_media(&trailing), Err(Error::Conflict)));
        }
        for (offset, replacement) in [
            (0, 2),
            (4, 255),
            (5, 0),
            (6, b'x'),
            (7, 6),
            (12, 0),
            (15, 128),
        ] {
            let mut malformed = direct.clone();
            malformed[offset] = replacement;
            assert!(
                matches!(decode_media(&malformed), Err(Error::Conflict)),
                "{offset}"
            );
        }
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
