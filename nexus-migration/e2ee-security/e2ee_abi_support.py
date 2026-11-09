"""Synthetic-only cross-version C ABI helpers; Python standard library only."""
import base64
import ctypes
import hashlib
import json
from pathlib import Path

KEY_A = bytes([7]) * 32
KEY_B = bytes([9]) * 32


def b64(data):
    return base64.b64encode(data).decode().rstrip("=")


class Core:
    def __init__(self, path):
        if not __debug__:
            raise RuntimeError("This assertion-based regression runner requires Python without -O/PYTHONOPTIMIZE")
        self.path = Path(path).resolve()
        self.sha256 = hashlib.sha256(self.path.read_bytes()).hexdigest()
        self.lib = ctypes.CDLL(str(self.path), mode=ctypes.RTLD_LOCAL)
        ptr = ctypes.POINTER(ctypes.c_uint8)
        self.lib.nexus_e2ee_call.argtypes = [ptr, ctypes.c_size_t, ptr, ctypes.c_size_t]
        self.lib.nexus_e2ee_call.restype = ctypes.c_void_p
        self.lib.nexus_e2ee_string_free.argtypes = [ctypes.c_void_p]
        self.lib.nexus_e2ee_string_free.restype = None
        self.calls = 0

    def call(self, request, key=KEY_A, error=None):
        data = json.dumps(request, separators=(",", ":"), sort_keys=True).encode()
        request_buf = (ctypes.c_uint8 * len(data)).from_buffer_copy(data)
        key_buf = (ctypes.c_uint8 * len(key)).from_buffer_copy(key)
        result_ptr = self.lib.nexus_e2ee_call(request_buf, len(data), key_buf, len(key))
        self.calls += 1
        assert result_ptr, "C ABI returned null"
        try:
            response = json.loads(ctypes.string_at(result_ptr))
        finally:
            # Always release with the same library which allocated the result.
            self.lib.nexus_e2ee_string_free(result_ptr)
        if error is not None:
            assert response == {"ok": False, "error": {"code": error}}, (request["op"], response)
            return response
        assert response.get("ok") is True, (request["op"], response)
        return response["result"]

    def version(self):
        return self.call({"op": "version"})


def payload(number, sender="alice", reverse=False):
    return {
        "body_b64": b64(("synthetic compatibility message " + str(number)).encode()),
        "chat_id": "synthetic-migration-chat", "client_temp_id": "m-" + str(number),
        "content_type": "text/plain; charset=utf-8", "envelope_type": "message",
        "recipient_device_id": "synthetic-a" if reverse else "synthetic-b",
        "sender_device_id": "synthetic-b" if reverse else "synthetic-a",
        "sender_user_id": sender, "sent_at_ms": 1794230000000,
    }


def expected(p, message):
    keys = ("chat_id", "client_temp_id", "envelope_type", "recipient_device_id", "sender_device_id", "sender_user_id")
    return {**{k: p[k] for k in keys}, "content_commitment": message["content_commitment"]}


def packet(p, result):
    return {"payload": p, "message": result["message"], "expected": expected(p, result["message"])}


def receive(core, pkt, pickle, key=KEY_B, error=None):
    result = core.call({"op": "session_decrypt", "session_pickle": pickle,
                       "ciphertext_b64": pkt["message"]["ciphertext_b64"],
                       "message_type": pkt["message"]["message_type"], "expected": pkt["expected"]}, key, error)
    if error is None:
        assert result["decrypted"]["payload"] == pkt["payload"]
    return result


def send(core, pickle, p, key=KEY_A):
    result = core.call({"op": "session_encrypt", "session_pickle": pickle, "payload": p}, key)
    return result, packet(p, result)


def account(core, device, key):
    return core.call({"op": "create_account", "device_id": device, "one_time_key_count": 4}, key)


def handshake(a_core, b_core, a=None, b=None):
    a = a or account(a_core, "synthetic-a", KEY_A)
    b = b or account(b_core, "synthetic-b", KEY_B)
    p = payload("prekey")
    first = a_core.call({"op": "outbound_encrypt", "account_pickle": a["account_pickle"],
                         "payload": p, "peer_key": b["bundle"]["one_time_keys"][0]}, KEY_A)
    first_packet = packet(p, first)
    inbound = b_core.call({"op": "inbound_decrypt", "account_pickle": b["account_pickle"],
                           "peer_curve25519": a["bundle"]["identity_key"]["curve25519"],
                           "ciphertext_b64": first["message"]["ciphertext_b64"],
                           "message_type": first["message"]["message_type"],
                           "expected": first_packet["expected"]}, KEY_B)
    assert inbound["decrypted"]["payload"] == p
    assert first["session_id"] == inbound["session_id"]
    reply, reply_packet = send(b_core, inbound["session_pickle"], payload("reply-0", "bob", True), KEY_B)
    accepted = receive(a_core, reply_packet, first["session_pickle"], KEY_A)
    assert accepted["session_id"] == first["session_id"]
    return {"a": a, "b": b, "first": first, "first_packet": first_packet,
            "inbound": inbound, "reply": reply, "reply_packet": reply_packet,
            "a_after_reply": accepted, "session_id": first["session_id"]}


def _varint(raw, offset):
    value = 0
    shift = 0
    while offset < len(raw) and shift <= 63:
        byte = raw[offset]; offset += 1
        value |= (byte & 127) << shift
        if byte < 128:
            return value, offset
        shift += 7
    raise AssertionError("Invalid synthetic protobuf varint")


def chain_index(message):
    """Inspect normal Olm V1 bytes independently of the library under test."""
    assert message["message_type"] == 1
    raw = base64.b64decode(message["ciphertext_b64"] + "=" * (-len(message["ciphertext_b64"]) % 4))
    assert raw[0] == 3, "Expected V1 truncated-MAC message"
    offset = 1
    while offset < len(raw) - 8:
        tag, offset = _varint(raw, offset)
        if tag & 7 == 0:
            value, offset = _varint(raw, offset)
            if tag >> 3 == 2:
                return value
        elif tag & 7 == 2:
            length, offset = _varint(raw, offset)
            offset += length
        else:
            raise AssertionError("Unexpected protobuf field")
    raise AssertionError("chain_index field must be present, including zero")
