"""Replay synthetic legacy pickles with ONLY the patched C ABI library.

Intended CI entry point: this file, e2ee_abi_support.py, and the immutable JSON
fixture. The vulnerable library and generator are deliberately not required.
Each ABI call loads a pickle; each next call consumes the returned persisted
pickle. This tests save/reload behavior, rather than only a live Rust object.
"""
import argparse
import base64
import copy
import hashlib
import json
from pathlib import Path
from e2ee_abi_support import Core, KEY_A, KEY_B, b64, chain_index, payload, receive, send

EXPECTED_LEGACY_FIXTURE_SHA256 = "6f7e0aaa50794e1f608cee9d4601fe13f741940ac95993ad3f5c6d8344e8255f"


def validate(library, fixture_path):
    core = Core(library)
    fixture_path = Path(fixture_path)
    fixture_bytes = fixture_path.read_bytes()
    fixture_sha256 = hashlib.sha256(fixture_bytes).hexdigest()
    if fixture_sha256 != EXPECTED_LEGACY_FIXTURE_SHA256:
        raise ValueError("Legacy fixture changed: preserve the original0.10.0 regression baseline")
    f = json.loads(fixture_bytes)
    assert f["schema"] == "nexus-e2ee-legacy-0.10.0-cabi-v1" and f["syntheticOnly"] is True
    assert f["provenance"]["coreVersion"]["vodozemac"] == "0.10.0"
    assert f["storageKeys"] == {"alice_hex": KEY_A.hex(), "bob_hex": KEY_B.hex()}
    version = core.version()
    assert version == {"api_version": 2, "algorithm": "vodozemac_olm_v1", "vodozemac": "0.11.2"}
    checks = []
    h, messages = f["handshake"], f["normalMessages"]
    for who, device, key in [("a", "synthetic-a", KEY_A), ("b", "synthetic-b", KEY_B)]:
        old = h[who]
        request = {"op": "export_unpublished_keys", "account_pickle": old["account_pickle"],
                   "device_id": device, "generate_one_time_keys": 0}
        restored = core.call(request, key)
        assert restored["bundle"] == old["bundle"]
        for obj in restored["bundle"]["one_time_keys"] + [restored["bundle"]["signed_prekey"]]:
            assert core.call({"op": "verify_key_object", "object": obj}, key) == {"valid": True}
        grown = core.call({**request, "account_pickle": restored["account_pickle"], "generate_one_time_keys": 1}, key)
        old_keys = {o["key_id"]: o for o in old["bundle"]["one_time_keys"]}
        new_keys = {o["key_id"]: o for o in grown["bundle"]["one_time_keys"]}
        assert len(new_keys) == len(old_keys) + 1
        assert all(new_keys[k] == v for k, v in old_keys.items())
        assert grown["bundle"]["identity_key"] == old["bundle"]["identity_key"]
        core.call(request, KEY_B if key == KEY_A else KEY_A, "invalid_pickle")
    consumed = core.call({"op": "export_unpublished_keys", "account_pickle": h["inbound"]["account_pickle"],
                          "device_id": "synthetic-b", "generate_one_time_keys": 0}, KEY_B)
    assert len(consumed["bundle"]["one_time_keys"]) == len(h["b"]["bundle"]["one_time_keys"]) - 1
    assert consumed["bundle"]["identity_key"] == h["b"]["bundle"]["identity_key"]
    checks.append("old accounts preserve identity, signed keys, next key id, and consumed one-time-key state; wrong key rejected")

    inbound_request = {"op": "inbound_decrypt", "account_pickle": h["b"]["account_pickle"],
                       "peer_curve25519": h["a"]["bundle"]["identity_key"]["curve25519"],
                       "ciphertext_b64": h["first"]["message"]["ciphertext_b64"],
                       "message_type": h["first"]["message"]["message_type"],
                       "expected": h["first_packet"]["expected"]}
    inbound = core.call(inbound_request, KEY_B)
    assert inbound["decrypted"]["payload"] == h["first_packet"]["payload"]
    assert inbound["session_id"] == h["session_id"]
    reply = receive(core, h["reply_packet"], h["first"]["session_pickle"], KEY_A)
    assert reply["session_id"] == h["session_id"] and chain_index(h["reply"]["message"]) == 0
    checks.append("old pre-key and first normal reply accepted with stable session id")

    zero = receive(core, messages["0"], h["reply"]["session_pickle"])
    assert chain_index(messages["0"]["message"]) == 0
    assert zero["session_id"] == h["session_id"]
    receive(core, messages["0"], zero["session_pickle"], error="decrypt_failed")
    receive(core, messages["0"], h["reply"]["session_pickle"], KEY_A, "invalid_pickle")
    checks.append("old normal chain index zero preserved; replay and wrong storage key rejected")

    state = f["b_before_127"]
    for index in [128, 127, 130, 129]:
        assert chain_index(messages[str(index)]["message"]) == index
        result = receive(core, messages[str(index)], state)
        state = result["session_pickle"]
        assert result["session_id"] == h["session_id"]
    receive(core, messages["128"], state, error="decrypt_failed")
    checks.append("old normal indices127/128 cross varint boundary, out of order, with persisted replay rejection")

    state = f["b_with_skipped_127_129"]
    for index in [128, 127, 129]:
        state = receive(core, messages[str(index)], state)["session_pickle"]
    for index in [130, 128]:
        receive(core, messages[str(index)], state, error="decrypt_failed")
    checks.append("old persisted skipped keys survive upgrade and consumed keys remain unavailable")

    a = h["a_after_reply"]["session_pickle"]
    b = h["reply"]["session_pickle"]
    first, pkt = send(core, a, payload("new-normal-zero"))
    assert chain_index(pkt["message"]) == 0
    b = receive(core, pkt, b)["session_pickle"]
    for index in range(3):
        second, pkt = send(core, b, payload("new-reply-" + str(index), "bob", True), KEY_B)
        b = second["session_pickle"]
        a = receive(core, pkt, first["session_pickle"] if index == 0 else a, KEY_A)["session_pickle"]
    third, pkt = send(core, a, payload("new-ratchet-zero"))
    assert chain_index(pkt["message"]) == 0
    receive(core, pkt, b)
    checks.append("old sessions continue new encryption and multiple bidirectional ratchets after save/reload")

    wrong = copy.deepcopy(messages["0"])
    wrong["expected"]["chat_id"] = "different-synthetic-chat"
    receive(core, wrong, h["reply"]["session_pickle"], error="envelope_mismatch")
    wrong = copy.deepcopy(messages["0"])
    wrong["expected"]["content_commitment"] = b64(bytes([23]) * 32)
    receive(core, wrong, h["reply"]["session_pickle"], error="commitment_mismatch")
    wrong = copy.deepcopy(messages["0"])
    ciphertext = bytearray(base64.b64decode(wrong["message"]["ciphertext_b64"] + "=" * (-len(wrong["message"]["ciphertext_b64"]) % 4)))
    ciphertext[-1] ^= 1
    wrong["message"]["ciphertext_b64"] = b64(ciphertext)
    receive(core, wrong, h["reply"]["session_pickle"], error="decrypt_failed")
    receive(core, messages["0"], h["reply"]["session_pickle"])
    checks.append("metadata, commitment and MAC tampering rejected; original persisted state remains usable")

    for size in [31, 33]:
        obj = dict(h["b"]["bundle"]["one_time_keys"][0])
        obj["identity_ed25519"] = b64(bytes([19]) * size)
        core.call({"op": "verify_key_object", "object": obj}, KEY_A, "invalid_key_signature")
    checks.append("malformed31/33-byte Ed25519 public keys return typed rejection, not panic/internal error")

    cache = f["cache"]
    request = {"op": "open_local_cache", "aad_b64": cache["aad_b64"], "sealed_b64": cache["sealed"]["sealed_b64"]}
    assert core.call(request, KEY_A) == {"plaintext_b64": cache["plaintext_b64"]}
    core.call(request, KEY_B, "decrypt_failed")
    core.call({**request, "aad_b64": b64(b"wrong scope")}, KEY_A, "decrypt_failed")
    checks.append("old local cache ciphertext opens unchanged, wrong key and AAD fail")
    return {"result": "PASS", "mode": "new-library-only-legacy-fixture-replay", "version": version,
            "librarySHA256": core.sha256, "fixtureSHA256": fixture_sha256,
            "cAbiCalls": core.calls, "checks": checks,
            "limits": ["Synthetic fixtures, no production keys/data or server", "No full E2EE product release claim", "No memory-zeroization empirical guarantee"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", required=True)
    parser.add_argument("--fixture", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    output = Path(args.output)
    if output.exists() or output.is_symlink():
        raise FileExistsError("Use a new output path for each run; existing results are not overwritten")
    result = validate(args.library, args.fixture)
    with output.open("x") as result_file:
        result_file.write(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result))


if __name__ == "__main__":
    main()
