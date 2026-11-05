#!/usr/bin/env python3
"""Qualify real composer sends on an explicitly copied offline Simulator.

The loopback coordinator is test-only. It reads committed NXC rows and owned
media; it never writes app databases or acknowledges a production operation.
"""
from __future__ import annotations

import argparse
import base64
from contextlib import contextmanager
import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import secrets
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import threading
import uuid
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
METHODS = {
    "edit-held": "testPreparedSendRetainsNewerABAEditor",
    "recover-held": "testPreparedSendRecoveryPreservesNewerDraft",
    "send-current": "testCurrentSendConsumesOnlyItsOwnDraft",
    "image": "testPastedImageHasDurableOwnedAttachment",
    "gallery": "testGalleryImageHasDurableOwnedAttachment",
    "admit-held": "testHoldAfterRustAdmission",
    "admit-recover": "testRecoverAfterRustAdmission",
    "commit-held": "testHoldAfterNativeCommitBeforeAck",
    "commit-recover": "testRecoverAfterNativeCommitBeforeAck",
    "unchanged-held": "testHoldPreparedUnchangedEditor",
    "unchanged-recover": "testRecoverPreparedUnchangedEditor",
}
STAGES = {
    "edit-held": ["draft-a", "prepared-a", "duplicate-a", "draft-b", "draft-a-again"],
    "recover-held": ["recovered-a", "recovered-a-twice"],
    "send-current": ["own-draft", "own-ack", "own-restarted"],
    "image": ["media-draft", "media-ack", "media-restarted"],
    "gallery": ["media-draft", "media-ack", "media-restarted"],
    "admit-held": ["admit-draft", "admit-held"],
    "admit-recover": ["admit-recovered", "admit-recovered-twice"],
    "commit-held": ["commit-draft", "commit-held"],
    "commit-recover": ["commit-recovered", "commit-recovered-twice"],
    "unchanged-held": ["unchanged-draft", "unchanged-held"],
    "unchanged-recover": ["unchanged-recovered", "unchanged-recovered-twice"],
}
spec = importlib.util.spec_from_file_location("draft_qa", ROOT / "nexus-migration/native-messaging-ui/run.py")
assert spec and spec.loader
qa = importlib.util.module_from_spec(spec)
spec.loader.exec_module(qa)
native_spec = importlib.util.spec_from_file_location("native_empty_editor_qa", Path(__file__).with_name("native_state.py"))
assert native_spec and native_spec.loader
native = importlib.util.module_from_spec(native_spec)
native_spec.loader.exec_module(native)


def require(value, message):
    if not value:
        raise ValueError(message)


def atomic_json(path, value):
    path = Path(path)
    temporary = path.with_name(path.name + ".writing")
    with temporary.open("w") as output:
        os.chmod(temporary, 0o600)
        json.dump(value, output, ensure_ascii=False, indent=2)
        output.flush()
        os.fsync(output.fileno())
    temporary.replace(path)


def decode_blob(data, digest):
    require(hashlib.sha256(data).hexdigest() == digest, "Stored payload hash differs")
    return json.loads(data)


def raw_snapshot(draft):
    return base64.b64decode(draft["snapshotBase64"], validate=True)


def has_marker(draft, marker):
    return marker.encode("utf-8") in raw_snapshot(draft)


@contextmanager
def readonly(path):
    require(path.is_file() and not path.is_symlink(), "Expected a regular existing store")
    db = sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True, timeout=3)
    try:
        db.execute("PRAGMA query_only=ON")
        db.execute("BEGIN")
        yield db
    finally:
        db.close()


@contextmanager
def baseline_readonly(path):
    # SQLite's mode=ro may update a WAL shared-memory index. Never let baseline
    # queries touch even that rebuildable sidecar in the original backup.
    with tempfile.TemporaryDirectory(prefix="nexus-baseline-read-") as temporary:
        target = Path(temporary) / path.name
        shutil.copyfile(path, target)
        wal = path.with_name(path.name + "-wal")
        if wal.exists():
            require(wal.is_file() and not wal.is_symlink(), "Unsafe baseline WAL")
            shutil.copyfile(wal, target.with_name(target.name + "-wal"))
        with readonly(target) as db:
            yield db


def database_state(path):
    with readonly(path) as db:
        require(db.execute("PRAGMA application_id").fetchone() == (0x4E584331,), "Wrong producer database identity")
        require(db.execute("PRAGMA quick_check").fetchone() == ("ok",), "Producer integrity failure")
        require(db.execute("PRAGMA foreign_key_check").fetchone() is None, "Producer reference integrity failure")
        drafts = {}
        for revision, payload, digest, consumed in db.execute("SELECT revision,payload,payload_hash,consumed_by FROM drafts"):
            draft = decode_blob(payload, digest)
            witness = draft["witness"]
            require(witness["revision"] == revision, "Draft revision differs")
            require(hashlib.sha256(raw_snapshot(draft)).hexdigest() == witness["snapshotHash"], "Draft snapshot hash differs")
            drafts[revision] = {**draft, "consumedBy": consumed}
        heads = [drafts[r] for (r,) in db.execute("SELECT revision FROM heads")]
        commands = {}
        for operation, payload, digest, receipt, receipt_hash in db.execute("SELECT operation_id,payload,payload_hash,receipt,receipt_hash FROM commands"):
            command = decode_blob(payload, digest)
            require(command["request"]["operationID"] == operation, "Command identity differs")
            command["receipt"] = None if receipt is None else decode_blob(receipt, receipt_hash)
            commands[operation] = command
        preparations = {}
        for operation, payload, digest in db.execute("SELECT operation_id,payload,payload_hash FROM preparations"):
            prepared = decode_blob(payload, digest)
            require(prepared["request"]["operationID"] == operation, "Preparation identity differs")
            preparations[operation] = prepared
        members = list(db.execute("SELECT client_id,operation_id,ordinal,random_id,native_id,cancelled_by FROM members ORDER BY operation_id,ordinal"))
        resources = {row[0]: row[1:] for row in db.execute("SELECT resource_id,digest,size,owned_path FROM resources")}
    return {"drafts": drafts, "heads": heads, "commands": commands, "preparations": preparations, "members": members, "resources": resources}


def verify_leases(leases, state, database):
    for lease in leases:
        identity = lease["resourceID"]
        require(state["resources"].get(identity) == (lease["sha256"], lease["size"], lease["ownedPath"]), "Lease registration differs")
        path = Path(lease["ownedPath"])
        expected = Path(str(database) + ".media") / lease["sha256"]
        require(path.resolve() == expected.resolve() and path.is_file() and not path.is_symlink(), "Lease is not an owned regular file")
        require(path.stat().st_size == lease["size"], "Lease length differs")
        digest = hashlib.sha256()
        with path.open("rb") as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(block)
        require(digest.hexdigest() == lease["sha256"], "Owned media bytes differ")


def matching_commands(state, marker):
    return [command for command in state["commands"].values()
            if any(member["text"] == marker for member in command["request"]["payload"]["messages"])]


def verify_preservation(baseline_group, account, producer_scope=None, canonical_context=None):
    """Verify the pre-P13 message bytes and original local media after app stop."""
    candidates = list((baseline_group / "nexus-telegram-local-preview/telegram-data").glob("account-*/postbox/db/db_sqlite"))
    require(len(candidates) == 1, "Expected exactly one backed-up baseline account")
    baseline = candidates[0].parents[2]
    scope = None if producer_scope is None else native.target_scope({"syntheticProducerScope": producer_scope}, account.name)
    if scope is not None:
        require(baseline.name == account.name, "Baseline producer account differs")
    metadata_updates = []
    canonical_updates = []
    byte_exact_drafts = 0
    target_seen = False
    with baseline_readonly(candidates[0]) as old_db, readonly(account / "postbox/db/db_sqlite") as new_db:
        before = dict(old_db.execute("SELECT key,value FROM t7"))
        after = dict(new_db.execute("SELECT key,value FROM t7"))
        require(bool(before), "Baseline history must be nonempty")
        draft_count = 0
        for table in ("t67", "t68"):
            def rows(db):
                # The thread editor table is lazy and absent when this account
                # has never had a thread draft. Absence is only an empty table.
                if not db.execute("SELECT 1 FROM sqlite_schema WHERE type='table' AND name=?", [table]).fetchone():
                    return {}
                return dict(db.execute(f"SELECT key,value FROM {table}"))
            original_drafts = rows(old_db)
            current_drafts = rows(new_db)
            for key, value in original_drafts.items():
                current = current_drafts.get(key)
                require(current is not None, "Original native draft row changed or disappeared")
                target = scope is not None and table == "t67" and key == int(scope["peerID"])
                if target:
                    target_seen = True
                    # A stored interface row can exist even when its composer
                    # is empty. Prove the whole original schema empty, never
                    # just its flat text, even when the current bytes match.
                    native.empty_interface(value)
                if current == value:
                    byte_exact_drafts += 1
                else:
                    require(target, "Original native draft row changed or disappeared")
                    proof = None
                    if native.interface_input_bytes(value) != native.interface_input_bytes(current):
                        require(canonical_context is not None, "Changed input lacks a qualified own projection")
                        proof = canonical_projection_evidence(account, scope, *canonical_context)
                    changes = native.verify_empty_metadata_change(value, current, None if proof is None else proof["projection"])
                    if "is" in changes:
                        canonical_updates.append({key: item for key, item in proof.items() if key != "projection"})
                    metadata = {key: item for key, item in changes.items() if key != "is"}
                    if metadata:
                        metadata_updates.append({"accountID": account.name, "scope": scope, "fields": metadata})
            draft_count += len(original_drafts)
        require(draft_count > 0, "Baseline drafts must be nonempty")
        require(scope is None or target_seen, "Authorized target baseline interface row is missing")
    require(all(after.get(key) == value for key, value in before.items()), "Original native history row changed or disappeared")
    count = 0
    for source in (baseline / "postbox/media").glob("telegram-local-file-*"):
        if not source.is_file():
            continue
        require(not source.is_symlink(), "Baseline local media must be a regular file")
        destination = account / "postbox/media" / source.name
        require(destination.is_file() and not destination.is_symlink(), "Original local media disappeared")
        def digest(path):
            result = hashlib.sha256()
            with path.open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    result.update(block)
            return result.digest()
        require(digest(source) == digest(destination), "Original local media bytes changed")
        count += 1
    require(count > 0, "Baseline local media must be nonempty")
    return {"preservedOriginalHistoryRows": len(before), "preservedOriginalDraftRows": draft_count,
            "byteExactOriginalDraftRows": byte_exact_drafts, "permittedEmptyEditorMetadataUpdates": metadata_updates,
            "permittedCanonicalEmptyInputProjections": canonical_updates,
            "preservedOriginalLocalMediaFiles": count,
            "missingOrChangedOriginalHistoryRows": 0, "missingOrChangedOriginalMediaFiles": 0}


def verify_backup_binding(receipt_path, receipt, baseline_group):
    expected = receipt_path.resolve().parent / "pre-p13-backup/group"
    require(baseline_group.resolve() == expected.resolve() and not baseline_group.is_symlink(), "Baseline does not belong to the approved QA backup")
    created = json.loads((receipt_path.resolve().parent / "created-device.json").read_text())
    require(created["deviceID"] == receipt["deviceID"] and created["name"] == receipt["deviceName"], "Backup device registration differs")
    require(receipt.get("sourceDeviceID") and receipt["sourceDeviceID"] != receipt["deviceID"], "A distinct stopped source backup is required")
    manifest_path = baseline_group.parent / "manifest.json"
    manifest = json.loads(manifest_path.read_text())
    group_entries = {key[len("group/"):]: digest for key, digest in manifest.items() if key.startswith("group/")}
    require(bool(group_entries), "Backup manifest has no group files")
    actual = {str(path.relative_to(baseline_group)) for path in baseline_group.rglob("*") if path.is_file()}
    require(actual == set(group_entries), "Baseline backup file inventory differs")
    derived_indexes = 0
    for relative, digest in group_entries.items():
        path = baseline_group / relative
        require(path.resolve().is_relative_to(baseline_group.resolve()) and path.is_file() and not path.is_symlink(), "Unsafe backup entry")
        if path.name.endswith("-shm"):
            database = path.with_name(path.name[:-4])
            require(database.is_file() and not database.is_symlink(), "SHM lacks its backed-up database")
            with database.open("rb") as stream:
                require(stream.read(16) == b"SQLite format 3\x00", "SHM sibling is not SQLite")
            derived_indexes += 1
        else:
            require(hashlib.sha256(path.read_bytes()).hexdigest() == digest, "Baseline backup hash differs")
    return {"manifestSHA256": hashlib.sha256(manifest_path.read_bytes()).hexdigest(),
            "receiptSHA256": hashlib.sha256(receipt_path.read_bytes()).hexdigest(), "verifiedGroupFileInventory": len(group_entries),
            "verifiedDurableFileHashes": len(group_entries) - derived_indexes, "rebuildableSQLiteSHMIndexes": derived_indexes}


def verify_gallery_seed(path, receipt_path, receipt):
    """Bind the sole synthetic imported photo to this exact owned Simulator."""
    root = receipt_path.resolve().parent
    require(path.resolve() == root / "gallery-seed.json" and path.is_file() and not path.is_symlink(), "Gallery seed must belong to the fixture")
    seed = json.loads(path.read_text())
    require(seed["deviceID"] == receipt["deviceID"] and seed["importedAssets"] == 1, "Gallery seed device or membership differs")
    require(seed["dimensions"] == [480, 320] and seed["existingAssetsPreserved"] == 6 and seed["libraryAssetCount"] == 7, "Unexpected synthetic library fixture")
    source = Path(seed["sourcePath"])
    require(source.resolve() == root / "nexus-synthetic-gallery.png" and source.is_file() and not source.is_symlink(), "Synthetic image source escaped fixture")
    require(hashlib.sha256(source.read_bytes()).hexdigest() == seed["sourceSHA256"], "Synthetic source bytes differ")
    media = Path.home() / "Library/Developer/CoreSimulator/Devices" / receipt["deviceID"] / "data/Media"
    asset = seed["asset"]
    require(asset["directory"] == "DCIM/100APPLE" and asset["filename"] == "IMG_0007.PNG" and asset["trashed"] == 0, "Unexpected imported photo path")
    imported = media / asset["directory"] / asset["filename"]
    require(imported.is_file() and not imported.is_symlink() and hashlib.sha256(imported.read_bytes()).hexdigest() == seed["sourceSHA256"], "Imported photo bytes differ")
    with readonly(media / "PhotoData/Photos.sqlite") as db:
        rows = list(db.execute("SELECT Z_PK,ZUUID,ZFILENAME,ZDIRECTORY,ZDATECREATED,ZTRASHEDSTATE FROM ZASSET ORDER BY Z_PK"))
    baseline = json.loads((root / "preexisting-photos.json").read_text())
    require(len(rows) == 7 and all(tuple(row) in rows for row in baseline) and len(baseline) == 6, "Original Photos asset records changed")
    expected = tuple(asset[key] for key in ("pk", "uuid", "filename", "directory", "creationDate", "trashed"))
    require([row for row in rows if list(row) not in baseline] == [expected], "Synthetic asset identity differs")
    # This localized label was observed on the same fixed QA locale/runtime.
    require(815588094 <= asset["creationDate"] < 815588095 and seed["photoLabel"] == "Photo 5 нояб. 2026\u202fг., 19:14:54", "Unreviewed photo accessibility identity")
    return {"manifestSHA256": hashlib.sha256(path.read_bytes()).hexdigest(), "sourceSHA256": seed["sourceSHA256"],
            "assetUUID": asset["uuid"], "photoLabel": seed["photoLabel"]}


def verify_command(command, state, database):
    request = command["request"]
    operation = request["operationID"]
    receipt = command["receipt"]
    if receipt is None:
        return False
    require(receipt["operationID"] == operation and receipt["fingerprint"] == command["fingerprint"], "Receipt does not acknowledge its exact command")
    require(receipt["disposition"] == "applied", "Synthetic send was not projected")
    members = [m for m in state["members"] if m[1] == operation]
    require(len(members) == len(request["payload"]["messages"]) == len(receipt["nativeIDs"]), "Projected membership differs")
    require([m[0] for m in members] == command["clientIDs"] and [m[3] for m in members] == command["randomIDs"], "Stable member identities differ")
    require([m[4] for m in members] == receipt["nativeIDs"] and len(set(receipt["nativeIDs"])) == len(members), "Native receipt IDs differ or duplicate")
    require(all(m[5] is None for m in members), "Unexpected cancellation of synthetic send")
    verify_leases(command["leases"], state, database)
    owned = {lease["resourceID"] for lease in command["leases"]}
    for message in request["payload"]["messages"]:
        for media in message["mediaReferences"]:
            local = set(media["resourceIDs"])
            remote = set(media["remoteResourceIDs"])
            require(local <= owned and local.isdisjoint(remote), "Typed media references are not owned by this command")
    verify_native_projection(command, state, database.parent.parent)
    return True


def native_receipt(account, operation):
    with readonly(account / "postbox/db/db_sqlite") as db:
        table = "t" + str(0x4E584331)
        if not db.execute("SELECT 1 FROM sqlite_schema WHERE type='table' AND name=?", [table]).fetchone():
            return None
        row = db.execute(f"SELECT value FROM {table} WHERE key=?", [operation.encode()]).fetchone()
        return None if row is None else json.loads(row[0])


def verify_native_projection(command, state, account):
    receipt = command["receipt"]
    operation = command["request"]["operationID"]
    require(native_receipt(account, operation) == receipt, "Rust acknowledgement lacks the exact native receipt")
    with readonly(account / "postbox/db/db_sqlite") as db:
        rows = list(db.execute("SELECT key,value FROM t7"))
    indexed = {}
    for key, value in rows:
        require(isinstance(key, bytes) and len(key) == 20, "Unexpected native message key format")
        identity = ":".join(str(int.from_bytes(key[start:end], "big", signed=True)) for start, end in ((0, 8), (8, 12), (16, 20)))
        indexed.setdefault(identity, []).append(value)
    for native_id, message in zip(receipt["nativeIDs"], command["request"]["payload"]["messages"]):
        candidates = indexed.get(native_id, [])
        require(len(candidates) == 1, "Acknowledged native history row is missing or duplicated")
        text = message["text"]
        require(text.encode() in candidates[0], "Native history row lost the submitted synthetic text")
        if text:
            expected = set()
            for other in state["commands"].values():
                if other["receipt"] is not None:
                    for identity, member in zip(other["receipt"]["nativeIDs"], other["request"]["payload"]["messages"]):
                        if member["text"] == text:
                            expected.add(identity)
            actual = {identity for identity, values in indexed.items() if any(text.encode() in value for value in values)}
            require(actual == expected, "Synthetic native history projection count differs from deliberate commands")


def canonical_projection_evidence(account, scope, scenario, mode, completed):
    """Bind an empty-state encoding change to this scenario's committed action."""
    require(mode in STAGES and completed == STAGES[mode], "Projection allowance requires every durable mode checkpoint")
    authorized = native.target_scope({"syntheticProducerScope": scenario["producerScope"]}, account.name)
    require(scope == authorized and scenario["draft-a"]["scope"] == scope, "Projection scenario scope differs")
    bindings = {
        "send-current": ("own-draft", "ownReceipt", "markerA", None),
        "image": ("media-draft", "mediaReceipt", "markerMedia", None),
        "gallery": ("media-draft", "mediaReceipt", "markerMedia", None),
        "admit-held": ("media-draft", "mediaReceipt", "markerMedia", scenario.get("attachmentMode", "image")),
        "admit-recover": ("admit-draft", "admitRecoveredReceipt", "markerAdmit", None),
        "commit-held": ("commit-draft", "commitNativeReceipt", "markerCommit", None),
        "commit-recover": ("commit-draft", "commitRecoveredReceipt", "markerCommit", None),
        "unchanged-held": ("commit-draft", "commitRecoveredReceipt", "markerCommit", "commit-recover"),
        "unchanged-recover": ("unchanged-draft", "unchangedRecoveredReceipt", "markerUnchanged", None),
    }
    require(mode in bindings, "This mode cannot normalize an original input")
    witness_key, receipt_key, marker_key, prerequisite = bindings[mode]
    if prerequisite:
        require(prerequisite in scenario["modesPassed"], "Prior empty projection mode was not qualified")
    witness = scenario[witness_key]
    require(witness["scope"] == scope, "Projected witness belongs to another editor scope")
    marker = scenario[marker_key]
    require(isinstance(marker, str) and marker.startswith("Nexus producer QA "), "Projection is not a synthetic scenario action")
    expected = scenario[receipt_key]
    operation = expected["operationID"]
    database = account / "nexus-rust/live-commands.sqlite"
    state = database_state(database)
    require(operation in state["commands"] and operation in state["preparations"], "Projection lacks its admitted prepared command")
    command = state["commands"][operation]
    request = command["request"]
    prepared = state["preparations"][operation]
    captured = prepared["request"]
    if witness_key in ("admit-draft", "commit-draft", "unchanged-draft"):
        prefix = witness_key.split("-")[0]
        require(scenario[prefix + "Operation"] == operation and scenario[prefix + "Identity"] ==
                {key: command[key] for key in ("clientIDs", "randomIDs", "fingerprint")},
                "Projection changed its scenario operation or stable identities")
    require(request["operationID"] == operation and request["kind"] == "send" and request["scope"] == scope
            and request["draft"] == witness, "Projection command is not this scenario's own send")
    require(captured["operationID"] == operation and captured["scope"] == scope and captured["draft"] == witness
            and request["preparationFingerprint"] == prepared["fingerprint"], "Projection preparation binding differs")
    account_id = int(account.name.removeprefix("account-"))
    require(0 <= account_id < 1 << 64, "Unsupported account folder identity")
    if account_id >= 1 << 63:
        account_id -= 1 << 64
    require(command["context"] == prepared["context"] and command["context"]["accountID"] == str(account_id)
            and command["sourceID"] == prepared["sourceID"] and command["sourceEpoch"] == prepared["sourceEpoch"],
            "Projection account or source identity differs")
    require(captured["consumptionProjectionBase64"] == request["consumptionProjectionBase64"], "Projection differs from its durable preparation")
    draft = state["drafts"].get(witness["revision"])
    require(draft and draft["witness"] == witness and draft["consumedBy"] == operation and has_marker(draft, marker),
            "Projection did not consume the exact synthetic draft")
    messages = request["payload"]["messages"]
    require(len(messages) == 1 and messages[0]["text"] == marker, "Projection is an unrelated send")
    require(expected["operationID"] == operation and expected["fingerprint"] == command["fingerprint"]
            and expected["disposition"] == "applied" and native_receipt(account, operation) == expected,
            "Projection lacks the exact applied native receipt")
    if mode == "commit-held":
        require(command["receipt"] is None, "Native-commit hold already has Rust acknowledgement")
        require(scenario["commitOperation"] == operation and scenario["commitIdentity"] ==
                {key: command[key] for key in ("clientIDs", "randomIDs", "fingerprint")}, "Native-commit hold identities differ")
        members = [member for member in state["members"] if member[1] == operation]
        require(len(members) == len(messages) == len(expected["nativeIDs"])
                and len(set(expected["nativeIDs"])) == len(members)
                and [m[0] for m in members] == command["clientIDs"] and [m[3] for m in members] == command["randomIDs"]
                and all(m[4] is None and m[5] is None for m in members), "Unacknowledged native-commit members differ")
        verify_leases(command["leases"], state, database)
        # Validate the native transaction without pretending Rust already ACKed.
        observed = {**command, "receipt": expected}
        observed_state = {**state, "commands": {**state["commands"], operation: observed}}
        verify_native_projection(observed, observed_state, account)
        disposition = "nativeCommittedBeforeRustAcknowledgement"
    else:
        require(command["receipt"] == expected and verify_command(command, state, database), "Projection is not Rust-acknowledged")
        disposition = "rustAcknowledged"
    projection = base64.b64decode(request["consumptionProjectionBase64"], validate=True)
    native.consumption_projection(projection)
    return {"accountID": account.name, "scope": scope, "operationID": operation,
            "witness": witness, "projectionSHA256": hashlib.sha256(projection).hexdigest(),
            "receipt": expected, "disposition": disposition, "sourceMode": prerequisite or mode,
            "normalization": "knownEmptyParagraphToOwnCanonicalEmptyBlocks", "projection": projection}


class Coordinator:
    def __init__(self, account, scenario_path, scenario, mode, output):
        self.account = account
        self.database = account / "nexus-rust/live-commands.sqlite"
        self.scenario_path = scenario_path
        self.scenario = scenario
        self.mode = mode
        self.output = output
        self.completed = []
        self.lock = threading.Lock()
        self.last_reason = "waiting"

    def save(self):
        atomic_json(self.scenario_path, self.scenario)

    def head(self, state, marker, after=None):
        candidates = [d for d in state["heads"] if has_marker(d, marker)]
        if not candidates:
            return None
        require(len(candidates) == 1, "Synthetic marker appears in multiple draft heads")
        value = candidates[0]
        if "producerScope" in self.scenario:
            authorized = self.scenario["producerScope"]
            require(value["witness"]["scope"] == {key: authorized[key] for key in ("peerID", "threadID")},
                    "Synthetic draft differs from the explicitly authorized editor scope")
        require(value["consumedBy"] is None, "Current synthetic draft was consumed prematurely")
        if after:
            current, previous = value["witness"], after
            require(current["scope"] == previous["scope"], "Editor scope changed")
            require(current["editorID"] == previous["editorID"] and current["draftID"] == previous["draftID"], "Editor identity changed during A/B/A")
            if current["generation"] <= previous["generation"] or current["revision"] <= previous["revision"]:
                return None
        return value["witness"]

    def own_command(self, state, name, marker):
        witness = self.scenario[name]
        candidates = [c for c in matching_commands(state, marker) if c["request"]["draft"] == witness]
        require(len(candidates) <= 1, "Duplicate command for one editor action")
        if not candidates or not verify_command(candidates[0], state, self.database):
            return None
        command = candidates[0]
        draft = state["drafts"][witness["revision"]]
        require(draft["consumedBy"] == command["request"]["operationID"], "Exact submitted draft was not consumed")
        scope_heads = [d for d in state["heads"] if d["witness"]["scope"] == witness["scope"]]
        require(len(scope_heads) == 1, "Missing current editor scope")
        head = scope_heads[0]
        if head["consumedBy"]:
            require(head["consumedBy"] == command["request"]["operationID"], "Another command consumed the current editor")
            cleared = base64.b64decode(command["request"]["consumptionProjectionBase64"], validate=True)
        else:
            if head["witness"]["revision"] <= witness["revision"]:
                return None
            cleared = raw_snapshot(head)
        if marker.encode() in cleared:
            return None
        return command

    def check(self, stage):
        with self.lock:
            require(stage in STAGES[self.mode], "Stage is not allowed for this scenario mode")
            if stage in self.completed:
                return True
            require(stage == STAGES[self.mode][len(self.completed)], "Checkpoint order differs")
            if not self.database.is_file():
                return False
            state = database_state(self.database)
            s = self.scenario
            a, b, media = s["markerA"], s["markerB"], s["markerMedia"]
            result = False
            if stage in ("draft-a", "draft-b", "draft-a-again", "own-draft", "media-draft", "admit-draft", "commit-draft", "unchanged-draft"):
                marker = {"draft-b": b, "media-draft": media, "admit-draft": s.get("markerAdmit"), "commit-draft": s.get("markerCommit"), "unchanged-draft": s.get("markerUnchanged")}.get(stage, a)
                previous = s.get("draft-a") if stage == "draft-b" else s.get("draft-b") if stage == "draft-a-again" else None
                witness = self.head(state, marker, previous)
                if witness:
                    s[stage] = witness
                    result = True
            elif stage in ("prepared-a", "duplicate-a"):
                status_path = self.account / "nexus-rust/producer-qa-status.json"
                if not status_path.is_file():
                    return False
                status = json.loads(status_path.read_text())
                if status.get("phase") != "AFTER_PREPARE":
                    return False
                require(status.get("networkAuthorized") is False, "Unexpected network authorization")
                prepared = state["preparations"].get(status["operationID"])
                if prepared is None:
                    return False
                request = prepared["request"]
                if request.get("draft") != s["draft-a"]:
                    return False
                same = [p for p in state["preparations"].values() if p["request"].get("draft") == s["draft-a"]]
                require(len(same) == 1, "Duplicate taps created multiple prepared operations")
                require(status["operationID"] not in state["commands"], "Prepare hold already admitted a command")
                require(state["drafts"][s["draft-a"]["revision"]]["consumedBy"] is None, "Prepare consumed the original draft")
                require(a.encode() in base64.b64decode(request["payloadBase64"], validate=True), "Prepared input lost original text")
                invocation = status.get("invocationID")
                require(isinstance(invocation, str) and str(uuid.UUID(invocation)) == invocation, "Missing unique DEBUG hold invocation")
                if stage == "duplicate-a":
                    require(s["preparedOperation"] == status["operationID"], "Second tap changed prepared identity")
                    if invocation == s["firstPrepareInvocation"]:
                        return False
                    s["secondPrepareInvocation"] = invocation
                else:
                    s["firstPrepareInvocation"] = invocation
                s["preparedOperation"] = status["operationID"]
                result = True
            elif stage in ("recovered-a", "recovered-a-twice"):
                operation = s["preparedOperation"]
                command = state["commands"].get(operation)
                if command and verify_command(command, state, self.database):
                    require(command["request"]["draft"] == s["draft-a"], "Recovered command changed original generation")
                    require(len(matching_commands(state, a)) == 1, "Recovery duplicated original A")
                    require(state["drafts"][s["draft-a"]["revision"]]["consumedBy"] == operation, "Original A was not consumed exactly once")
                    new = self.head(state, a)
                    if new:
                        # A reopened controller must retain the newer A, whether
                        # it adopts the exact witness or a real subsequent edit.
                        require(new["revision"] >= s["draft-a-again"]["revision"], "Recovery selected an older draft")
                        original = state["drafts"][s["draft-a-again"]["revision"]]
                        require(original["consumedBy"] is None, "Old operation consumed newer A")
                        receipt = command["receipt"]
                        if stage.endswith("twice"):
                            require(receipt == s["recoveredReceipt"], "Replay changed native IDs")
                        s["recoveredReceipt"] = receipt
                        result = True
            elif stage in ("own-ack", "own-restarted", "media-ack", "media-restarted"):
                is_media = stage.startswith("media-")
                name, marker = ("media-draft", media) if is_media else ("own-draft", a)
                command = self.own_command(state, name, marker)
                if command:
                    require(len(matching_commands(state, marker)) == (1 if is_media else 2), "Unexpected number of intentional sends")
                    if is_media:
                        require(bool(command["leases"]), "Image send has no durable owned resources")
                        require(any(ref["kind"] == "image" and ref["resourceIDs"] for member in command["request"]["payload"]["messages"] for ref in member["mediaReferences"]), "Image metadata lacks local media ownership")
                    key = "mediaReceipt" if is_media else "ownReceipt"
                    if stage.endswith("restarted"):
                        require(command["receipt"] == s[key], "Restart changed projected identities")
                    s[key] = command["receipt"]
                    result = True
            elif stage in ("admit-held", "commit-held"):
                prefix = stage.split("-")[0]
                marker = s["markerAdmit" if prefix == "admit" else "markerCommit"]
                witness = s[prefix + "-draft"]
                phase = "AFTER_ADMIT" if prefix == "admit" else "AFTER_NATIVE_COMMIT"
                status_path = self.account / "nexus-rust/producer-qa-status.json"
                if not status_path.is_file():
                    return False
                status = json.loads(status_path.read_text())
                if status.get("phase") != phase:
                    return False
                candidates = matching_commands(state, marker)
                require(len(candidates) <= 1, "Held send created duplicate commands")
                if not candidates:
                    return False
                command = candidates[0]
                operation = command["request"]["operationID"]
                require(status.get("operationID") == operation and status.get("networkAuthorized") is False, "Hold does not identify the submitted command")
                require(command["request"]["draft"] == witness, "Held command changed original draft witness")
                require(state["drafts"][witness["revision"]]["consumedBy"] == operation, "Admission did not consume its original draft")
                require(command["receipt"] is None, "Hold was already acknowledged in Rust")
                native = native_receipt(self.account, operation)
                if prefix == "admit":
                    require(native is None, "Admission hold already projected native history")
                else:
                    if native is None:
                        return False
                    require(native["operationID"] == operation and native["fingerprint"] == command["fingerprint"], "Native commit receipt differs")
                    require(native["disposition"] == "applied" and len(native["nativeIDs"]) == len(command["clientIDs"]), "Native commit membership differs")
                    require(len(set(native["nativeIDs"])) == len(native["nativeIDs"]), "Native commit contains duplicate identities")
                    s[prefix + "NativeReceipt"] = native
                s[prefix + "Operation"] = operation
                s[prefix + "Identity"] = {"clientIDs": command["clientIDs"], "randomIDs": command["randomIDs"], "fingerprint": command["fingerprint"]}
                result = True
            elif stage == "unchanged-held":
                status_path = self.account / "nexus-rust/producer-qa-status.json"
                if not status_path.is_file():
                    return False
                status = json.loads(status_path.read_text())
                if status.get("phase") != "AFTER_PREPARE":
                    return False
                prepared = state["preparations"].get(status.get("operationID"))
                if prepared is None or prepared["request"].get("draft") != s["unchanged-draft"]:
                    return False
                operation = prepared["request"]["operationID"]
                require(status.get("networkAuthorized") is False and operation not in state["commands"], "Unchanged prepare hold already admitted")
                require(state["drafts"][s["unchanged-draft"]["revision"]]["consumedBy"] is None, "Preparation consumed unchanged draft")
                require(s["markerUnchanged"].encode() in base64.b64decode(prepared["request"]["payloadBase64"], validate=True), "Preparation lost unchanged input")
                s["unchangedOperation"] = operation
                result = True
            elif stage.startswith(("admit-recovered", "commit-recovered", "unchanged-recovered")):
                prefix = stage.split("-")[0]
                marker = s[{"admit": "markerAdmit", "commit": "markerCommit", "unchanged": "markerUnchanged"}[prefix]]
                command = self.own_command(state, prefix + "-draft", marker)
                if command:
                    require(len(matching_commands(state, marker)) == 1, "Crash replay duplicated held send")
                    require(command["request"]["operationID"] == s[prefix + "Operation"], "Crash replay changed operation identity")
                    identity = {key: command[key] for key in ("clientIDs", "randomIDs", "fingerprint")}
                    if prefix != "unchanged" or stage.endswith("twice"):
                        require(identity == s[prefix + "Identity"], "Crash replay changed stable identities")
                    s[prefix + "Identity"] = identity
                    require(native_receipt(self.account, s[prefix + "Operation"]) == command["receipt"], "Rust receipt differs from same-transaction native receipt")
                    if prefix == "commit":
                        require(command["receipt"] == s[prefix + "NativeReceipt"], "Recovery changed pre-crash native IDs")
                    if stage.endswith("twice"):
                        require(command["receipt"] == s[prefix + "RecoveredReceipt"], "Second recovery changed projected identity")
                    s[prefix + "RecoveredReceipt"] = command["receipt"]
                    result = True
            if result:
                self.completed.append(stage)
                self.save()
                atomic_json(self.output / "checkpoints.json", {"completed": self.completed, "networkAuthorized": False})
            return result


def validate_observed_recovery(state, scenario):
    """Validate a failed UI run's narrow durable endpoint without promoting it."""
    operation = scenario["preparedOperation"]
    require(operation in state["preparations"] and operation not in state["commands"], "Observed preparation is no longer pending")
    require(not state["commands"], "Diagnostic recovery requires the untouched first held command")
    require(state["preparations"][operation]["request"].get("draft") == scenario["draft-a"], "Observed preparation changed draft witness")
    require(scenario["firstPrepareInvocation"] != scenario["secondPrepareInvocation"], "Two prepare invocations were not observed")
    for name, marker in (("draft-a", scenario["markerA"]), ("draft-b", scenario["markerB"]), ("draft-a-again", scenario["markerA"])):
        witness = scenario[name]
        current = state["drafts"].get(witness["revision"])
        require(current and current["witness"] == witness and current["consumedBy"] is None and has_marker(current, marker), "Observed draft generation changed")
    head = [d for d in state["heads"] if d["witness"] == scenario["draft-a-again"]]
    require(len(head) == 1, "Observed newest A is not the current head")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--receipt", type=Path, required=True)
    parser.add_argument("--scenario", type=Path, required=True, help="Private persistent manifest, created only by edit-held")
    parser.add_argument("--baseline-group", type=Path, required=True, help="Original stopped pre-P13 group backup; read only")
    parser.add_argument("--mode", choices=METHODS, required=True)
    parser.add_argument("--gallery-seed", type=Path, help="Explicit owned synthetic Photos fixture; selects gallery instead of Paste")
    parser.add_argument("--recover-observed-state", type=Path,
                        help="Explicit diagnostic recover-held from a failed run with all five durable checkpoints; never promotes edit-held")
    args = parser.parse_args()
    if args.recover_observed_state and args.mode != "recover-held":
        parser.error("--recover-observed-state is only valid for diagnostic recover-held")
    receipt = json.loads(args.receipt.read_text())
    require(receipt.get("syntheticNativeHistoryAuthorized") is True, "Synthetic history authorization is required")
    identifier, name = qa.validate_device(receipt)
    backup_binding = verify_backup_binding(args.receipt, receipt, args.baseline_group)
    gallery = None if args.gallery_seed is None else verify_gallery_seed(args.gallery_seed, args.receipt, receipt)
    group = Path(qa.output("xcrun", "simctl", "get_app_container", identifier, qa.BUNDLE, qa.GROUP))
    accounts = list((group / "nexus-telegram-local-preview/telegram-data").glob("account-*/postbox/db/db_sqlite"))
    require(len(accounts) == 1, "Exactly one copied local preview account is required")
    account = accounts[0].parents[2]
    native.target_scope(receipt, account.name)
    args.scenario = args.scenario.resolve()
    require(args.scenario.is_relative_to((ROOT / "nexus-migration/.local").resolve()), "Scenario manifests must remain in ignored private QA artifacts")
    if args.mode == "edit-held":
        require(not args.scenario.exists(), "Never overwrite an existing scenario")
        # Establish the empty target from immutable pre-P13 bytes before any UI
        # typing. The first durable witness must later match this exact scope.
        initial_preservation = verify_preservation(args.baseline_group, account, receipt["syntheticProducerScope"])
        token = uuid.uuid4().hex[:12]
        scenario = {"version": 1, "deviceID": identifier, "deviceName": name,
                    "markerA": f"Nexus producer QA {token} A",
                    "markerB": f"Nexus producer QA {token} B new draft",
                    "markerMedia": f"Nexus producer QA {token} image caption",
                    "markerAdmit": f"Nexus producer QA {token} admission crash",
                    "markerCommit": f"Nexus producer QA {token} native commit crash",
                    "markerUnchanged": f"Nexus producer QA {token} unchanged preparation", "textEntryMethod": "ASCII typing without Return",
                    "backupBinding": backup_binding, "producerScope": receipt["syntheticProducerScope"],
                    "initialPreservation": initial_preservation, "attachmentMode": "gallery" if gallery else "image",
                    "galleryBinding": gallery, "modesPassed": []}
        args.scenario.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        atomic_json(args.scenario, scenario)
    else:
        require(args.scenario.is_file() and not args.scenario.is_symlink(), "Expected an existing private scenario")
        scenario = json.loads(args.scenario.read_text())
        require((scenario["deviceID"], scenario["deviceName"]) == (identifier, name), "Scenario belongs to another device")
        require(scenario["backupBinding"] == backup_binding, "Baseline or fixture receipt changed between qualification modes")
        require(scenario["producerScope"] == receipt["syntheticProducerScope"], "Authorized producer scope changed")
        require(scenario["draft-a"]["scope"] == native.target_scope(receipt, account.name), "Original durable witness has another scope")
        require(scenario.get("galleryBinding") == gallery, "Gallery seed binding changed")
        require(args.mode not in ("image", "gallery") or args.mode == scenario.get("attachmentMode", "image"), "Wrong attachment entrypoint for this scenario")
        required = {"recover-held": "edit-held", "send-current": "recover-held", "image": "send-current", "gallery": "send-current",
                    "admit-held": scenario.get("attachmentMode", "image"), "admit-recover": "admit-held", "commit-held": "admit-recover",
                    "commit-recover": "commit-held", "unchanged-held": "commit-recover", "unchanged-recover": "unchanged-held"}[args.mode]
        if args.recover_observed_state:
            run = args.recover_observed_state.resolve()
            require(run.is_relative_to((ROOT / "nexus-migration/.local/native-producer-ui").resolve()), "Observed run must be a private producer QA artifact")
            require(scenario["modesPassed"] == [], "Diagnostic prerequisite override only applies to the first failed mode")
            checkpoints = json.loads((run / "checkpoints.json").read_text())
            require(checkpoints.get("completed") == STAGES["edit-held"] and checkpoints.get("networkAuthorized") is False, "Failed run lacks the complete narrow durable observations")
            prior = json.loads(qa.output("xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(run / "Result.xcresult"), "--compact"))
            require(prior.get("result") == "Failed" and prior.get("failedTests") == 1 and prior.get("passedTests") == 0, "Diagnostic recovery must retain a recorded failed XCTest")
            configs = prior.get("devicesAndConfigurations", [])
            require(len(configs) == 1 and configs[0]["device"]["deviceId"].upper() == identifier, "Failed observation came from another device")
            validate_observed_recovery(database_state(account / "nexus-rust/live-commands.sqlite"), scenario)
            scenario["diagnosticPrerequisite"] = {"mode": "edit-held", "xctestResult": "Failed", "run": run.name,
                "narrowDurableEndpointVerified": True, "promotedToPass": False}
        else:
            require(required in scenario["modesPassed"], "Preceding scenario did not pass")
        require(args.mode not in scenario["modesPassed"], "This intentional send scenario already passed")
    work = ROOT / "nexus-migration/.local/native-producer-ui" / str(uuid.uuid4())
    work.mkdir(parents=True, mode=0o700)
    coordinator = Coordinator(account, args.scenario, scenario, args.mode, work)
    token = secrets.token_urlsafe(32)

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            if not hmac.compare_digest(self.headers.get("X-Nexus-QA-Token", ""), token):
                self.send_error(403)
                return
            try:
                result = {"ready": coordinator.check(self.path.lstrip("/"))}
            except sqlite3.OperationalError:
                result = {"ready": False}
            except (ValueError, KeyError, TypeError, OSError) as error:
                result = {"ready": False, "fatal": str(error)}
            data = json.dumps(result).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    project = work / "NexusTelegramTests.xcodeproj"
    shutil.copytree(ROOT / "telegram-integration/NexusTelegramTests.xcodeproj", project)
    source = work / "UITests/NexusTelegramSmokeTests.swift"
    source.parent.mkdir()
    shutil.copyfile(Path(__file__).with_name("NexusNativeProducerTests.swift"), source)
    project_file = project / "project.pbxproj"
    model = plistlib.loads(project_file.read_bytes())
    for entry in model["objects"].values():
        settings = entry.get("buildSettings", {})
        if "PRODUCT_BUNDLE_IDENTIFIER" in settings:
            settings["PRODUCT_BUNDLE_IDENTIFIER"] = "com.nexuscorp.chat.migration.producerqa"
    project_file.write_bytes(plistlib.dumps(model, sort_keys=False))
    scheme = project / "xcshareddata/xcschemes/NexusTelegramSmokeTests.xcscheme"
    document = ET.parse(scheme)
    action = document.getroot().find("TestAction")
    require(action is not None, "Missing test action")
    action.set("shouldUseLaunchSchemeArgsEnv", "NO")
    variables = ET.SubElement(action, "EnvironmentVariables")
    for key, value in {"NEXUS_QA_GALLERY_ASSET_LABEL": gallery["photoLabel"] if gallery else "",
                       "NEXUS_QA_DEVICE_ID": identifier, "NEXUS_QA_DEVICE_NAME": name,
                       "NEXUS_QA_PRODUCER_AUTHORIZED": "1", "NEXUS_QA_MARKER_A": scenario["markerA"],
                       "NEXUS_QA_MARKER_B": scenario["markerB"], "NEXUS_QA_MARKER_MEDIA": scenario["markerMedia"],
                       "NEXUS_QA_MARKER_ADMIT": scenario["markerAdmit"], "NEXUS_QA_MARKER_COMMIT": scenario["markerCommit"],
                       "NEXUS_QA_MARKER_UNCHANGED": scenario["markerUnchanged"],
                       "NEXUS_QA_COORDINATOR": f"http://127.0.0.1:{server.server_port}",
                       "NEXUS_QA_COORDINATOR_TOKEN": token}.items():
        ET.SubElement(variables, "EnvironmentVariable", key=key, value=value, isEnabled="YES")
    document.write(scheme, encoding="utf-8", xml_declaration=True)
    result = work / "Result.xcresult"
    command = ["xcodebuild", "test", "-project", str(project), "-scheme", "NexusTelegramSmokeTests",
               "-destination", "id=" + identifier, "-derivedDataPath", str(work / "DerivedData"),
               "-resultBundlePath", str(result), "-parallel-testing-enabled", "NO", "-jobs", "2",
               "-maximum-concurrent-test-simulator-destinations", "1",
               "-only-testing:NexusTelegramSmokeTests/NexusNativeProducerTests/" + METHODS[args.mode],
               "CODE_SIGNING_ALLOWED=NO"]
    require(qa.validate_device(receipt) == (identifier, name), "QA device changed before execution")
    print("Running one copied offline producer scenario; private artifacts:", work, flush=True)
    try:
        with (work / "xcodebuild.log").open("w") as log:
            status = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT).returncode
        require(status == 0, "XCTest failed; inspect private xcodebuild.log")
        report = json.loads(qa.output("xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result), "--compact"))
        require(report.get("passedTests") == 1 and report.get("failedTests") == 0 and report.get("skippedTests") == 0
                and report.get("expectedFailures") == 0 and report.get("result") == "Passed", "Exactly one passing non-skipped test is required")
        configurations = report.get("devicesAndConfigurations", [])
        require(len(configurations) == 1 and configurations[0]["device"]["deviceId"].upper() == identifier, "XCTest used another device")
        require(coordinator.completed == STAGES[args.mode], "Required durable checkpoints are incomplete")
        require(qa.validate_device(receipt) == (identifier, name), "QA device changed during execution")
        preservation = verify_preservation(args.baseline_group, account, scenario["producerScope"],
                                           (scenario, args.mode, coordinator.completed))
        atomic_json(work / "preservation.json", preservation)
        scenario["modesPassed"].append(args.mode)
        coordinator.save()
        atomic_json(work / "summary.json", report)
        print("PASS: real producer UI + committed Rust witnesses:", args.mode)
        return 0
    except BaseException:
        atomic_json(work / "outcome.json", {"mode": args.mode, "result": "Failed", "completedDurableCheckpoints": coordinator.completed,
                                          "modePromotedToPass": False})
        raise
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=5)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError, ET.ParseError) as error:
        print("Qualification refused:", error, file=sys.stderr)
        raise SystemExit(1)
