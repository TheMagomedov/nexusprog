"""Qualify recipient-scoped forwarding through each real Git view and the retained mirror."""
import copy
import json
import unittest

import check_boundary as boundary
import check_current_native as native
from test_phase28_boundary import FeedSourceGenerationChecks, ROOT
from test_phase30_boundary import verify_workflow_views

PRODUCT = "74d7dceb97a4526a6d28e304e4832a9d4dcfb980"


class FeedForwardingReleaseTests(FeedSourceGenerationChecks, unittest.TestCase):
    load_approval = staticmethod(boundary.phase31_approval)
    load_previous = staticmethod(boundary.phase30_approval)
    verify_manifest = staticmethod(native.verify_forward_manifest)
    group = "P31 Feed forwarding"
    previous_sha = boundary.PHASE30_SHA256
    release = boundary.PHASE32_PARENT
    mirror = boundary.PHASE31_MIRROR
    path_count, mirror_count = 32, 10
    mode_probe = "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedForwardJournal.swift"
    symlink_target = "ServerFeedPostPublication.swift"

    def test_inventory_matches_the_complete_forwarding_delta(self):
        changed = boundary.git(ROOT, "diff", "--name-only", self.approval["parentCommit"], PRODUCT, "--",
                               "nexus-chat-swift/Sources", "nexus-chat-swift/Tests", "nexus-core", "nexus-core-ffi")
        self.assertEqual(set(changed.decode().splitlines()), set(self.approval["sourceSHA256"]))
        root = boundary.tree(ROOT, PRODUCT)
        for path, digest in boundary.COMPOSER_INPUT_SOURCES.items():
            self.assertEqual(boundary.blob_state(ROOT, root[path]), {"mode": "100644", "sha256": digest})
        workflow = (ROOT / ".github/workflows/native-source-ci.yml").read_text()
        filters = [item.strip()[3:-1] for item in workflow.split("  pull_request:")[0].splitlines()
                   if item.strip().startswith('- "') and item.strip().endswith('"')]
        for name in self.approval["sourceSHA256"]:
            self.assertTrue(any(name == pattern or (pattern.endswith("/**") and name.startswith(pattern[:-2]))
                                for pattern in filters), name)
        for phase in (30, 31):
            self.assertIn(f"python3 -m unittest discover -s nexus-migration -p test_phase{phase}_boundary.py", workflow)

    def test_only_reviewed_existing_mirror_hashes_can_advance(self):
        # Added sources must be absent in the predecessor, existing sources must already exist.
        digest = self.approval["sourceSHA256"]
        prefix = "nexus-chat-swift/Sources/"
        old = {n.removeprefix(prefix) for n in self.mirror - boundary.PHASE31_NEW_MIRROR}
        new = {n.removeprefix(prefix) for n in boundary.PHASE31_NEW_MIRROR}
        self.assertEqual((len(old), len(new)), (7, 3))
        other = "NexusFeed/Other.swift"
        before = {"schema": 1, "sourceRevision": "keep", "resources": ["icon.png"], "modules": ["NexusFeed"],
                  "files": {name: "old" for name in old} | {other: "keep"}}
        after = copy.deepcopy(before)
        after["files"].update({name: digest[prefix + name] for name in old | new})

        def verify(a, b):
            self.verify_manifest(json.dumps(a).encode(), json.dumps(b).encode())

        verify(before, after)
        for name in old:
            with self.subTest(missing_original=name), self.assertRaisesRegex(ValueError, "existing mirror file"):
                verify(before | {"files": {k: v for k, v in before["files"].items() if k != name}}, after)
        for name in new:
            with self.subTest(unexpected_original=name), self.assertRaisesRegex(ValueError, "new mirror file"):
                verify(before | {"files": before["files"] | {name: "unreviewed"}}, after)
        for name in old | new:
            for files in (after["files"] | {name: "old"}, {k: v for k, v in after["files"].items() if k != name}):
                with self.subTest(target=name), self.assertRaisesRegex(ValueError, "only its reviewed mirror hashes"):
                    verify(before, after | {"files": files})
        for key, value in (("files", after["files"] | {other: "changed"}), ("files", after["files"] | {"NexusAppFeature/extra.swift": "extra"}),
                           ("resources", []), ("modules", ["NexusChatList"]), ("sourceRevision", "changed")):
            with self.subTest(field=key), self.assertRaisesRegex(ValueError, "only its reviewed mirror hashes"):
                verify(before, after | {key: value})

    def test_fifth_ci_step_requires_the_complete_predecessor_and_verified_probe_inputs(self):
        path = boundary.SWIFT_CI_WORKFLOW
        prior = boundary.git(ROOT, "show", self.approval["parentCommit"] + ":" + path)
        previous = boundary.git(ROOT, "show", boundary.PHASE30_PARENT + ":" + path)
        self.assertEqual(prior, boundary.swift_ci_with_post_loopback(previous))
        accepted = boundary.swift_ci_with_forward_loopback(prior)
        marker = b"      - name: Verify recipient-scoped Feed forwarding"
        verify_workflow_views(self, self.release, accepted, (
            prior, accepted.replace(marker, b"      - continue-on-error: true\\n        name: Verify recipient-scoped Feed forwarding"),
            accepted.replace(b"feed-forward-loopback/run.py", b"feed-loopback/run.py"),
            accepted.replace(b"feed-post-publication-loopback/run.py", b"feed-loopback/run.py"),
            accepted.replace(b"attachment-loopback/run.py", b"feed-loopback/run.py")))
        prefix = "nexus-migration/"
        paths = ["feed-forward-loopback/" + sub for sub in ("Probe.swift", "run.py", "UITests.swift", "run_ui.py")]
        paths.extend(("feed-loopback/build_probe.py", "feed-pages-loopback/build_sim.py", "feed-interaction-loopback/run.py",
                      "feed-post-publication-loopback/run.py", "feed-loopback/run.py"))
        staged = boundary.tree(ROOT, boundary.git(ROOT, "write-tree").decode().strip())
        committed, product = boundary.tree(ROOT, self.release), boundary.tree(ROOT, PRODUCT)
        for name in paths:
            p = prefix + name
            with self.subTest(path=p):
                self.assertEqual((committed[p], staged[p]), (product[p], product[p]))
                self.assertEqual(boundary.working_state(ROOT / p), boundary.blob_state(ROOT, product[p]))
