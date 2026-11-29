#!/usr/bin/env python3
"""Compare outgoing attributes via the production Rust repository and pinned Swift object codecs."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import struct
import subprocess
import sys
import tempfile
from contextlib import closing

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
PB = "submodules/Postbox/Sources/"
CORE = "submodules/TelegramCore/Sources/SyncCore/"
HASH = "submodules/MurMurHash32/"
PATCH = ROOT / "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"

def materialize(native, work):
    pinned = subprocess.check_output(["git", "-C", ROOT, "rev-parse", "HEAD:telegram-ios"], text=True).strip()
    files = [PB + file + ".swift" for file in ["Coding", "ItemCollection", "IntermediateMessage", "MessageHistoryTable"]]
    files += [CORE + "SyncCore_" + file + ".swift" for file in ["StandaloneAccountTransaction", "OutgoingMessageInfoAttribute", "MediaReference"]]
    files += [HASH + "PublicHeaders/MurMurHash32/MurMurHash32.h", HASH + "Sources/MurMurHash32.m"]
    source = work / "sources"
    for file in files:
        path = source / file
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_bytes(subprocess.check_output(["git", "-C", native, "show", f"{pinned}:{file}"]))
    files.append(PB + "NexusHistoryAuthority.swift")
    subprocess.run(["git", "apply", "--whitespace=nowarn", *["--include="+file for file in files], PATCH], cwd=source, check=True)
    subprocess.run([sys.executable, HERE / "native_oracle.py", work, source], check=True)

def build_fixture(work, target):
    crate = work / "fixture"
    (crate / "src").mkdir(parents=True)
    shutil.copyfile(HERE / "fixture.rs", crate / "src/main.rs")
    shutil.copyfile(ROOT / "nexus-core/Cargo.lock", crate / "Cargo.lock")
    manifest = '[package]\nname="outgoing-parity-fixture"\nversion="0.0.0"\nedition="2024"\n[dependencies]\n'
    manifest += f'nexus-core={{path={json.dumps(str(ROOT / "nexus-core"))}}}\nserde_json="1"\n'
    (crate / "Cargo.toml").write_text(manifest)
    subprocess.run(["cargo", "build", "--offline", "--manifest-path", crate / "Cargo.toml", "--target-dir", target], check=True)
    return target / "debug/outgoing-parity-fixture"

def b64(value):
    return base64.b64encode(value).decode("ascii")

def unb64(value):
    return base64.b64decode(value, validate=True)

def query_rows(work, fixture, label, changes):
    directory = work / label
    directory.mkdir()
    inputs = directory / "changes.json"
    inputs.write_text(json.dumps(changes))
    result = subprocess.run([fixture, directory / "history.sqlite", inputs], capture_output=True, check=True, text=True)
    return {row["key"]: row["layout"] for row in map(json.loads, result.stdout.splitlines())}

def render(work, raw, layout, outgoing=None):
    window = layout["attributes"]
    start = window["offset"]
    frame = raw[start:start+window["length"]]
    request = {"frame": b64(frame), "outgoing": outgoing if outgoing is not None else layout.get("outgoingAttribute")}
    result = subprocess.run([work / "oracle"], input=json.dumps(request)+"\n", capture_output=True, check=True, text=True)
    return json.loads(result.stdout)

def change(table, key, value):
    return {"table": table, "keyBase64": key, "beforeBase64": None, "afterBase64": value}

def synthetic(work, fixture):
    frames = json.loads(subprocess.check_output([work / "oracle", "generate"], text=True))
    inputs = []
    names = {}
    for i, (name, frame) in enumerate(sorted(frames.items())):
        key = b64(struct.pack(">qiii", -6, -4, 325, i))
        names[key] = name
        inputs.append(change("t7", key, b64(bytes(24) + unb64(frame) + bytes(8))))
    layouts = query_rows(work, fixture, "synthetic", inputs)
    result = {}
    for row in inputs:
        key = row["keyBase64"]
        name, raw, layout = names[key], unb64(row["afterBase64"]), layouts[key]
        output = render(work, raw, layout)
        assert output["typed"] == (0 if name == "nested" else 1)
        if name == "mixed":
            assert output["orderedRenderedCount"] == 4
            assert render(work, raw, layout, layout["outgoingAttribute"] | {"index": 0})["typed"] == 0
        result[name] = output
    return result

def readonly(copy):
    return sqlite3.connect(copy.resolve().as_uri()+"?mode=ro", uri=True)

def retained(work, fixture, snapshot, label):
    group = snapshot / "group"
    mirrors = list(group.rglob("nexus-rust/live-history.sqlite"))
    if len(mirrors) != 1:
        raise ValueError("Expected one stopped QA account with a history mirror")
    mirror = mirrors[0]
    db = mirror.parents[1] / "postbox/db/db_sqlite"
    paths = [mirror, *db.parent.glob(db.name+"*")]
    def checksums():
        return [hashlib.sha256(path.read_bytes()).digest() for path in paths]
    before = checksums()
    copy = work / (label+"-source")
    copy.mkdir()
    for path in paths:
        shutil.copyfile(path, copy / path.name)
    old_exports = {unb64(attr["rawBase64"]) for path in (snapshot/"app").rglob("messages.ndjson")
                   for line in path.read_text().splitlines() for attr in json.loads(line)["attributes"]
                   if attr["type"] == "OutgoingMessageInfoAttribute"}
    with closing(readonly(copy / db.name)) as native:
        rows = {b64(key): value for key, value in native.execute("SELECT key,value FROM t7")}
    current = [change("t7", key, b64(value)) for key,value in rows.items()]
    layouts = query_rows(work, fixture, label+"-current", current)
    typed = exported = 0
    for key, raw in rows.items():
        layout = layouts[key]
        if not layout:
            continue
        typed += render(work, raw, layout)["typed"]
        if info := layout.get("outgoingAttribute"):
            pos = layout["attributes"]["offset"]+4
            for index in range(info["index"]+1):
                length, = struct.unpack_from("<i", raw, pos)
                pos += 4
                if index == info["index"]:
                    exported += raw[pos:pos+length] in old_exports
                pos += length
    queued = []
    history = {}
    with closing(readonly(copy / mirror.name)) as db:
        for seq, queuekey in db.execute("SELECT initial_sequence,key_b64 FROM records WHERE table_name='t11' AND initial_payload='' ORDER BY initial_sequence"):
            records = [row for (chunk,) in db.execute("SELECT changes FROM chunks WHERE sequence=? ORDER BY chunk_index", (seq,))
                       for row in json.loads(chunk)]
            ns, mid, peer = struct.unpack(">iiq", unb64(queuekey))
            indexkey = b64(struct.pack(">qii", peer, ns, mid))
            def get(table, key):
                return next(row for row in records if row["table"] == table and row["keyBase64"] == key)
            index = get("t4", indexkey)
            timestamp, = struct.unpack_from("<i", unb64(index["afterBase64"]), 1)
            key = b64(struct.pack(">qiii", peer, ns, timestamp, mid))
            msg, queue = get("t7",key), get("t11",queuekey)
            assert queue["afterBase64"] == "" and all(r["beforeBase64"] is None for r in (index, msg, queue))
            queued.extend([queue, index, msg])
            history[key] = unb64(msg["afterBase64"])
    queued_typed = 0
    if queued:
        queued_layouts = query_rows(work, fixture, label+"-queued", queued)
        assert set(queued_layouts) == set(history)
        queued_typed = sum(render(work, raw, queued_layouts[key])["typed"] for key,raw in history.items())
    assert before == checksums()
    return {"currentRows": len(rows), "currentTyped": typed, "currentObjectsAlsoInNativeExports": exported,
            "historicalQueueTriplets":len(history), "historicalTyped":queued_typed, "originalChecksumsUnchanged":True}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-source", type=Path, default=ROOT / "telegram-ios")
    parser.add_argument("--snapshot", type=Path, action="append", default=[], help="Stopped single-account QA group/app snapshot")
    parser.add_argument("--expect-retained", nargs=3, type=int, metavar=("MESSAGES", "OUTGOING", "QUEUED"),
                        help="Assert these counts on every supplied snapshot")
    args = parser.parse_args()
    if args.expect_retained and not args.snapshot:
        parser.error("--expect-retained requires an explicit --snapshot")
    with tempfile.TemporaryDirectory(prefix="nexus-outgoing-parity-") as temp:
        work = Path(temp)
        target = Path(os.environ.get("CARGO_TARGET_DIR", work / "target")).resolve()
        materialize(args.native_source, work)
        fixture = build_fixture(work, target)
        results = {"synthetic": synthetic(work, fixture), "retained": []}
        for i,snapshot in enumerate(args.snapshot):
            stats = retained(work, fixture, snapshot, f"snapshot-{i}")
            if args.expect_retained:
                observed = [stats["currentRows"], stats["currentTyped"], stats["historicalTyped"]]
                if observed != args.expect_retained or stats["historicalTyped"] != stats["historicalQueueTriplets"]:
                    raise ValueError(f"Unexpected coverage counts {observed}")
            results["retained"].append(stats)
        print(json.dumps(results, indent=2))

if __name__=="__main__":
    main()
