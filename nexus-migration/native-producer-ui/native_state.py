"""Fail-closed decoding of the known empty native editor fixture, for QA only.

This is not a general migration codec. Unknown fields, types, object hashes or
nonempty content are refused. Production stores are never written here.
"""
import re
import struct


def require(value, message):
    if not value:
        raise ValueError("Native empty editor: " + message)


class Reader:
    def __init__(self, data):
        require(isinstance(data, bytes) and len(data) <= 65536, "invalid payload size")
        self.data, self.offset = data, 0

    def take(self, count):
        require(0 <= count <= len(self.data) - self.offset, "truncated payload")
        result = self.data[self.offset:self.offset + count]
        self.offset += count
        return result

    def number(self, format):
        return struct.unpack("<" + format, self.take(struct.calcsize("<" + format)))[0]

    def length(self, limit=65536):
        result = self.number("i")
        require(0 <= result <= limit, "invalid length")
        return result

    def object(self, depth):
        type_hash = self.number("i")
        return type_hash, fields(self.take(self.length()), depth + 1)


def fields(data, depth=0):
    require(depth < 16, "nested payload limit")
    reader, result = Reader(data), {}
    while reader.offset < len(data):
        require(len(result) < 64, "field count limit")
        start = reader.offset
        count = reader.number("b")
        require(0 < count <= 64, "invalid field name")
        try:
            key = reader.take(count).decode("utf-8")
        except UnicodeDecodeError as error:
            raise ValueError("Native empty editor: invalid field encoding") from error
        require(key not in result, "duplicate field")
        kind = reader.number("b")
        if kind == 0:
            value = reader.number("i")
        elif kind == 2:
            value = reader.number("b")
            require(value in (0, 1), "invalid boolean encoding")
            value = bool(value)
        elif kind == 4:
            try:
                value = reader.take(reader.length()).decode("utf-8")
            except UnicodeDecodeError as error:
                raise ValueError("Native empty editor: invalid string encoding") from error
        elif kind == 5:
            value = reader.object(depth)
        elif kind == 6:
            value = [reader.number("i") for _ in range(reader.length(128))]
        elif kind == 8:
            value = [reader.object(depth) for _ in range(reader.length(128))]
        elif kind == 10:
            value = reader.take(reader.length())
        elif kind == 11:
            value = None
        else:
            raise ValueError("Native empty editor: unknown or unsupported value type")
        result[key] = (kind, value, data[start:reader.offset])
    return result


def keys(value, expected):
    require(set(value) == set(expected), "unknown or missing schema fields")


def value(record, kind):
    require(record[0] == kind, "unexpected field type")
    return record[1]


def equal(record, kind, expected):
    require(value(record, kind) == expected, "nonempty or unexpected editor field")


def object_fields(record, type_hash, expected):
    actual_hash, nested = value(record, 5)
    require(actual_hash == type_hash, "unknown object schema")
    keys(nested, expected)
    return nested


def empty_interface(data, *, canonical_blocks=False):
    """Prove the exact known empty schema; canonical blocks need a separate proof."""
    outer = fields(data)
    keys(outer, ("associatedMessageIds", "data"))
    equal(outer["associatedMessageIds"], 6, [])
    internal = fields(value(outer["data"], 10))
    # No synchronized input, scroll anchor or media draft may be hidden here.
    keys(internal, ("opaqueData",))
    opaque = fields(value(internal["opaqueData"], 10))
    return empty_state(opaque, canonical_blocks=canonical_blocks)


def empty_state(opaque, *, canonical_blocks=False):
    keys(opaque, ("ts", "is", "dup;", "replyMessageSubject", "fm", "fo", "em",
                  "ss", "as", "hss", "mrm", "mds", "sip", "inputLanguage"))
    require(value(opaque["ts"], 0) >= 0, "invalid timestamp")
    language = opaque["inputLanguage"]
    require(language[0] == 11 or (language[0] == 4 and
            re.fullmatch(r"[A-Za-z0-9_-]{1,64}", language[1]) is not None), "invalid input language")
    for name in ("replyMessageSubject", "fm", "fo", "em", "ss", "as", "hss", "mds"):
        equal(opaque[name], 11, None)
    equal(opaque["dup;"], 6, [])
    equal(opaque["mrm"], 0, 0)
    equal(opaque["sip"], 0, 0)
    # Exact type hashes of the retained fixture schema (Postbox Coding.swift).
    input_state = object_fields(opaque["is"], -2004565900, ("cm", "at", "as0", "as1"))
    equal(input_state["as0"], 0, 0)
    equal(input_state["as1"], 0, 0)
    legacy = object_fields(input_state["at"], -2070791054, ("text", "attributes"))
    equal(legacy["text"], 4, "")
    equal(legacy["attributes"], 6, [])
    content = object_fields(input_state["cm"], -897196838, ("schemaVersion", "blocks"))
    equal(content["schemaVersion"], 0, 1)
    if canonical_blocks:
        equal(content["blocks"], 6, [])
        return opaque
    blocks = value(content["blocks"], 8)
    require(len(blocks) == 1 and blocks[0][0] == -366659680, "nonempty or unknown content blocks")
    block = blocks[0][1]
    keys(block, ("kind", "paragraph"))
    equal(block["kind"], 0, 0)
    paragraph = object_fields(block["paragraph"], 1122543562, ("style", "runs"))
    equal(paragraph["runs"], 6, [])
    style = object_fields(paragraph["style"], -1846669340, ("kind",))
    equal(style["kind"], 0, 0)
    return opaque


def consumption_projection(data):
    """Decode only the captured version-1 empty snapshot used by this fixture."""
    wrapper = fields(data)
    keys(wrapper, ("version", "state", "disabledURLPreviews", "videoFrames", "previewOptions"))
    equal(wrapper["version"], 0, 1)
    equal(wrapper["disabledURLPreviews"], 6, [])
    equal(wrapper["videoFrames"], 6, [])
    options = object_fields(wrapper["previewOptions"], -266720515, ("positionBelowText",))
    equal(options["positionBelowText"], 2, True)
    type_hash, state = value(wrapper["state"], 5)
    require(type_hash == 496797676, "unknown captured state type")
    return empty_state(state, canonical_blocks=True)


def interface_input_bytes(data):
    outer = fields(data)
    keys(outer, ("associatedMessageIds", "data"))
    equal(outer["associatedMessageIds"], 6, [])
    internal = fields(value(outer["data"], 10))
    keys(internal, ("opaqueData",))
    opaque = fields(value(internal["opaqueData"], 10))
    require("is" in opaque, "missing input state")
    return opaque["is"][2]


def verify_empty_metadata_change(before, after, projection=None):
    original = empty_interface(before)
    current = empty_interface(after, canonical_blocks=projection is not None)
    if projection is not None:
        projected = consumption_projection(projection)
        # The change is exactly the captured canonical input, never an inferred
        # empty state. All other persisted fields retain baseline raw bytes.
        require(current["is"][2] == projected["is"][2], "input differs from own consumption projection")
        require(list(current) == list(projected), "projection state field order differs")
        require(current["ts"][1] >= projected["ts"][1], "timestamp predates own projection")
        for key in current:
            if key not in ("ts", "inputLanguage"):
                require(current[key][2] == projected[key][2], "state differs from own consumption projection")
        before_input = value(original["is"], 5)[1]
        after_input = value(current["is"], 5)[1]
        require(list(before_input) == list(after_input), "input field order changed")
        require(all(before_input[key][2] == after_input[key][2] for key in before_input if key != "cm"),
                "noncanonical input field changed")
        before_content = value(before_input["cm"], 5)[1]
        after_content = value(after_input["cm"], 5)[1]
        require(list(before_content) == list(after_content) and
                before_content["schemaVersion"][2] == after_content["schemaVersion"][2], "content schema changed")
    before_outer, after_outer = fields(before), fields(after)
    require(list(before_outer) == list(after_outer) and
            before_outer["associatedMessageIds"][2] == after_outer["associatedMessageIds"][2],
            "non-metadata envelope changed")
    require(list(original) == list(current), "non-metadata field order changed")
    require(current["ts"][1] >= original["ts"][1], "timestamp moved backwards")
    changes = {}
    for key in original:
        if original[key][2] != current[key][2]:
            require(key in ("ts", "inputLanguage") or (key == "is" and projection is not None), "non-metadata field changed")
            if key == "is":
                changes[key] = {"before": "knownEmptyParagraph", "after": "ownCanonicalEmptyBlocks"}
            else:
                changes[key] = {"before": original[key][1], "after": current[key][1]}
    require(before == after or bool(changes), "non-metadata encoding changed")
    return changes


def target_scope(receipt, account_name):
    target = receipt.get("syntheticProducerScope")
    require(isinstance(target, dict), "missing explicit producer scope")
    keys(target, ("accountID", "peerID", "threadID"))
    require(target["accountID"] == account_name, "account scope differs")
    peer = target["peerID"]
    require(isinstance(peer, str) and re.fullmatch(r"-?[1-9][0-9]*", peer) is not None,
            "invalid peer scope")
    require(-(1 << 63) <= int(peer) < (1 << 63), "peer scope overflow")
    require(target["threadID"] is None, "thread editor is not qualified by this fixture")
    return {"peerID": peer, "threadID": None}
