"""Correlate every application request with its preceding XCUI tap and validate loaded rows."""
from collections import Counter
import json
from pathlib import Path
import sys

from build_sim import digest
from fixture import CAP, COMMAND, EXACT, IDS, PAGE, PREF, require


def read(path):
    return json.loads(path.read_text())


def verify(out):
    manifest = read(out / "attachments/manifest.json")
    files = [entry for test in manifest for entry in test["attachments"]]
    history, = [entry for entry in files if entry["suggestedHumanReadableName"].startswith("user-taps_")]
    taps = read(out / "attachments" / history["exportedFileName"])
    expected = {
        "launch": ["cap", "prefs", "timeline.1"],
        "author.open": ["author.1"], "author.more": ["author.2"], "author.expire": ["author.3:410"],
        "author.reload": ["author.1", "author.2"], "author.close": [],
        "tag.open": ["tag.1"], "tag.more": ["tag.2"], "tag.close": [],
        "saved.open": ["saved.1"], "saved.more": ["saved.2"],
        "saved.remove": ["exact", "unbookmark", "exact", "prefs", "exact", "saved.1", "saved.2"],
        "saved.close": [], "saved.reopen": ["saved.1"],
        "folder.open": ["folder.1"], "folder.more": ["folder.2"], "folder.deny": ["folder.3:403"], "folder.close": []}
    require([tap["tap"] for tap in taps] == list(expected)[1:], "unexpected taps")
    observed = {stage: [] for stage in expected}
    trace = read(out / "http-trace.json")
    for row in trace:
        stage = next((tap["tap"] for tap in reversed(taps) if tap["time"] <= row["time"]), "launch")
        label = ("{}.{}".format(row["scope"], row["page"]) if row["path"] == PAGE else
                 {CAP: "cap", PREF: "prefs", EXACT + IDS[1]: "exact", COMMAND: "unbookmark"}[row["path"]])
        observed[stage].append(label if row["status"] == 200 else f"{label}:{row['status']}")
        require(row["account"] == ("public" if row["path"] == CAP else "A"), "credential scope")
    require(observed == expected, f"unexpected or preemptive requests: {observed}")
    pages = [row for row in trace if row["path"] == PAGE]
    groups = {}
    for page in pages:
        previous = groups.setdefault(page["session"], [])
        require(page["cursor"] == (previous[-1]["next"] if previous else None), "cursor not issued by this session")
        require(previous == [] or page["scope"] == previous[-1]["scope"], "query changed mid-window")
        previous.append(page)
    server = read(out / "server.json")
    require(server["bind"] == "127.0.0.1" and server["errors"] == [] and server["revision"] == 13
            and server["bookmarks"] == [IDS[0], *IDS[2:]], "fixture end state")
    saved_pages = [r["item"] for r in pages if r["scope"] == "saved"]
    require(saved_pages == [IDS[0], IDS[1], IDS[0], IDS[2], IDS[0]], "unbookmarked row retained or extra page")
    shots = [x for x in files if x["exportedFileName"].endswith(".png")]
    require(len(shots) == 7, "missing or unexpected screenshot")
    identity = read(out / "identity.json")
    summary = {**identity, "bind": server["bind"], "userTaps": len(taps), "httpRequests": len(trace), "pageRequests": len(pages),
               "statusCounts": Counter(row["status"] for row in trace), "privateRequests": sum(r["account"] == "A" for r in trace),
               "sessions": len(groups), "commands": sum(r["path"] == COMMAND for r in trace), "screenshotCount": len(shots),
               "httpAfterEachUserAction": observed, "sqlite": read(out / "database.json"), "traceSHA256": digest(out / "http-trace.json")}
    (out / "receipt.json").write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n")
    print(f"PASS {len(taps)} taps, {len(pages)} page requests, {len(trace)} HTTP requests, {len(groups)} windows, {len(shots)} screenshots")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
