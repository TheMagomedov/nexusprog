"""Temporary-repository regression tests; never mutate the working repository."""
from pathlib import Path
import copy
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import hashlib

import check_boundary as boundary


class BoundaryTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nexus-boundary-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.git("init", "-q")
        self.git("config", "user.name", "Boundary test")
        self.git("config", "user.email", "boundary@example.invalid")
        (self.root / "app").mkdir()
        (self.root / "app/source.swift").write_text("let original = true\n")
        (self.root / "LICENSE").write_text("Existing attribution remains\n")
        self.git("add", ".")
        self.git("commit", "-qm", "checkpoint fixture")
        self.checkpoint = self.git("rev-parse", "HEAD").strip()
        # Synthetic repositories have their own checkpoint and exact exceptions.
        self.phase4 = {"reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase4_approval = boundary.phase4_approval
        mock = patch.object(boundary, "phase4_approval", return_value=self.phase4)
        mock.start()
        self.addCleanup(mock.stop)
        self.phase5 = {"parentCommit": None, "ffiSourceModules": []}
        self.real_phase5_approval = boundary.phase5_approval
        mock = patch.object(boundary, "phase5_approval", return_value=self.phase5)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase6 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase6_approval = boundary.phase6_approval
        mock = patch.object(boundary, "phase6_approval", return_value=self.phase6)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase7 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase7_approval = boundary.phase7_approval
        mock = patch.object(boundary, "phase7_approval", return_value=self.phase7)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase8 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase8_approval = boundary.phase8_approval
        mock = patch.object(boundary, "phase8_approval", return_value=self.phase8)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase9 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase9_approval = boundary.phase9_approval
        mock = patch.object(boundary, "phase9_approval", return_value=self.phase9)
        mock.start()
        self.addCleanup(mock.stop)
        self.phase10 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase10_approval = boundary.phase10_approval
        mock = patch.object(boundary, "phase10_approval", return_value=self.phase10)
        mock.start()
        self.addCleanup(mock.stop)
        self.phase11 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase11_approval = boundary.phase11_approval
        mock = patch.object(boundary, "phase11_approval", return_value=self.phase11)
        mock.start()
        self.addCleanup(mock.stop)
        self.phase12 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase12_approval = boundary.phase12_approval
        mock = patch.object(boundary, "phase12_approval", return_value=self.phase12)
        mock.start()
        self.addCleanup(mock.stop)
        self.phase13 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase13_approval = boundary.phase13_approval
        mock = patch.object(boundary, "phase13_approval", return_value=self.phase13)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase14 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase14_approval = boundary.phase14_approval
        mock = patch.object(boundary, "phase14_approval", return_value=self.phase14)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase15 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase15_approval = boundary.phase15_approval
        mock = patch.object(boundary, "phase15_approval", return_value=self.phase15)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase16 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase16_approval = boundary.phase16_approval
        mock = patch.object(boundary, "phase16_approval", return_value=self.phase16)
        mock.start()
        self.addCleanup(mock.stop)

        self.security = {"parentCommit": None, "reviewedFiles": {}}
        self.real_security_approval = boundary.security_20261109_approval
        mock = patch.object(boundary, "security_20261109_approval", return_value=self.security)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase17 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase17_approval = boundary.phase17_approval
        mock = patch.object(boundary, "phase17_approval", return_value=self.phase17)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase18 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase18_approval = boundary.phase18_approval
        mock = patch.object(boundary, "phase18_approval", return_value=self.phase18)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase19 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase19_approval = boundary.phase19_approval
        mock = patch.object(boundary, "phase19_approval", return_value=self.phase19)
        mock.start()
        self.addCleanup(mock.stop)

        self.phase20 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase20_approval = boundary.phase20_approval
        mock = patch.object(boundary, "phase20_approval", return_value=self.phase20)
        mock.start()
        self.addCleanup(mock.stop)

        client = patch.object(boundary, "networking_query_approval",
                              return_value={"parentCommit": None, "reviewedFiles": {}})
        client.start()
        self.addCleanup(client.stop)

        package_review = patch.object(boundary, "app_package_approval",
                                      return_value={"parentCommit": None, "reviewedFiles": {}})
        package_review.start()
        self.addCleanup(package_review.stop)

        self.phase21 = {"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []}
        self.real_phase21_approval = boundary.phase21_approval
        mock = patch.object(boundary, "phase21_approval", return_value=self.phase21)
        mock.start()
        self.addCleanup(mock.stop)

        phase22 = patch.object(boundary, "phase22_approval",
                               return_value={"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []})
        phase22.start()
        self.addCleanup(phase22.stop)
        phase23 = patch.object(boundary, "phase23_approval",
                               return_value={"parentCommit": None, "reviewedFiles": {}, "ffiSourceModules": []})
        phase23.start()
        self.addCleanup(phase23.stop)
        phase25 = patch.object(boundary, "phase25_approval",
                               return_value={"parentCommit": None, "reviewedFiles": {}, "sourceSHA256": {}})
        phase25.start()
        self.addCleanup(phase25.stop)
        accessibility = patch.object(boundary, "phase25_accessibility_approval",
                                     return_value={"parentCommit": None, "reviewedFiles": {}, "sourceSHA256": {}})
        accessibility.start()
        self.addCleanup(accessibility.stop)
        commands = patch.object(boundary, "phase26_approval",
                                return_value={"parentCommit": None, "reviewedFiles": {}, "sourceSHA256": {}})
        commands.start()
        self.addCleanup(commands.stop)
        pages = patch.object(boundary, "phase27_approval",
                             return_value={"parentCommit": None, "reviewedFiles": {}, "sourceSHA256": {}})
        pages.start()
        self.addCleanup(pages.stop)
        publication = patch.object(boundary, "phase28_approval",
                                   return_value={"parentCommit": None, "reviewedFiles": {}, "sourceSHA256": {}})
        publication.start()
        self.addCleanup(publication.stop)
        editor = patch.object(boundary, "phase29_approval",
                              return_value={"parentCommit": None, "reviewedFiles": {}, "sourceSHA256": {}})
        editor.start()
        self.addCleanup(editor.stop)
        posts = patch.object(boundary, "phase30_approval",
                             return_value={"parentCommit": None, "reviewedFiles": {}, "sourceSHA256": {}})
        posts.start()
        self.addCleanup(posts.stop)
        forwarding = patch.object(boundary, "phase31_approval",
                                  return_value={"parentCommit": None, "reviewedFiles": {}, "sourceSHA256": {}})
        forwarding.start()
        self.addCleanup(forwarding.stop)
        avatars = patch.object(boundary, "phase32_approval",
                               return_value={"parentCommit": None, "reviewedFiles": {}, "sourceSHA256": {}})
        avatars.start()
        self.addCleanup(avatars.stop)

    def git(self, *arguments):
        return subprocess.check_output(["git", *arguments], cwd=self.root, stderr=subprocess.PIPE).decode()

    def check(self):
        return boundary.check_tree_boundary(self.root, self.checkpoint)

    def core_fixture(self):
        core = self.root / "nexus-core"
        (core / "src").mkdir(parents=True)
        (core / "Cargo.toml").write_text('''[package]
name = "nexus-core"
version = "0.1.0"
edition = "2024"
rust-version = "1.85"
publish = false
[dependencies]
rusqlite = { version = "=0.40.2", features = ["bundled"] }
fs2 = "=0.4.3"
serde = { version = "=1.0.228", features = ["derive"] }
serde_json = { version = "=1.0.150", features = ["arbitrary_precision"] }
unicode-segmentation = "=1.13.3"
unicode-normalization = "=0.1.26"
sha2 = "=0.10.9"
[lib]
crate-type = ["rlib", "staticlib"]
''')
        lock = Path(__file__).resolve().parents[1] / "nexus-core/Cargo.lock"
        (core / "Cargo.lock").write_bytes(lock.read_bytes())
        (core / "src/lib.rs").write_text("#![forbid(unsafe_code)]\npub fn identity(id: u64) -> u64 { id }\n")
        return core

    def test_independent_app_entry_checks_real_generations_before_comparing_native_history(self):
        existing, added = "app/source.swift", "app/view.swift"
        contents = {existing: b"new entry\n", added: b"new view\n"}
        approved = {key: hashlib.sha256(value).hexdigest() for key, value in contents.items()}
        original = boundary.tree(self.root, self.checkpoint)
        with patch.object(boundary, "APP_ENTRY_PARENT", self.checkpoint), patch.object(boundary, "APP_ENTRY_SOURCES", approved):
            boundary.verify_app_entry(self.root, original.copy(), original.copy())
            (self.root / existing).write_bytes(contents[existing])
            with self.assertRaisesRegex(ValueError, "Mixed independent app"):
                boundary.verify_app_entry(self.root, original.copy(), original.copy())
            (self.root / added).write_bytes(contents[added])
            self.git("add", "app")
            self.git("commit", "-qm", "app entry")
            committed = boundary.tree(self.root, "HEAD")
            staged = committed.copy()
            boundary.verify_app_entry(self.root, committed, staged)
            self.assertEqual(original, committed)
            self.assertEqual(original, staged)
            (self.root / added).write_text("modified view")
            with self.assertRaisesRegex(ValueError, "Unreviewed independent app"):
                boundary.verify_app_entry(self.root, original.copy(), original.copy())

    def test_chat_composer_requires_the_complete_fix_in_each_git_view(self):
        repo = Path(__file__).resolve().parents[1]
        sources = boundary.COMPOSER_INPUT_SOURCES
        parent = boundary.COMPOSER_INPUT_PARENT
        product = "ac9d8434baed225e4ddc083c5b0a0bc6baa9a339"
        self.assertEqual(len(sources), 4)
        for name in sources:
            local = self.root / name
            local.parent.mkdir(parents=True, exist_ok=True)
            local.write_bytes(boundary.git(repo, "show", parent + ":" + name))
        self.git("add", ".")
        base = boundary.tree(self.root, self.git("write-tree").strip())
        for name, digest in sources.items():
            current = boundary.git(repo, "show", product + ":" + name)
            self.assertEqual(hashlib.sha256(current).hexdigest(), digest)
            (self.root / name).write_bytes(current)
        self.git("add", ".")
        self.git("commit", "-qm", "complete native text fix")
        approved = boundary.tree(self.root, "HEAD")
        def verify(committed, staged):
            boundary.verify_source_generation(self.root, committed.copy(), staged.copy(), base, sources, "chat composer")
        verify(approved, approved)
        for name in sources:
            with self.subTest(path=name):
                mode, blob = base[name]
                self.git("update-index", "--cacheinfo", mode, blob, name)
                mixed = boundary.tree(self.root, self.git("write-tree").strip())
                with self.assertRaisesRegex(ValueError, "Mixed chat composer generation in staged"):
                    verify(approved, mixed)
                with self.assertRaisesRegex(ValueError, "Mixed chat composer generation in committed"):
                    verify(mixed, approved)
                self.git("checkout-index", "-f", "--", name)
                with self.assertRaisesRegex(ValueError, "Mixed chat composer generation in working-tree"):
                    verify(approved, approved)
                (self.root / name).write_bytes(boundary.git(repo, "show", product + ":" + name))
                self.git("add", name)

    def test_build_260_accepts_only_the_four_version_line_changes_in_each_git_view(self):
        name = "nexus-chat-swift/Nexus.xcodeproj/project.pbxproj"
        new = (Path(__file__).resolve().parents[1] / name).read_bytes()
        old = new
        for current, previous in ((b"CURRENT_PROJECT_VERSION = 260;", b"CURRENT_PROJECT_VERSION = 256;"),
                                  (b"MARKETING_VERSION = 1.1.0;", b"MARKETING_VERSION = 1.0.249;")):
            self.assertEqual(old.count(current), 2)
            old = old.replace(current, previous)
        self.assertEqual(tuple(hashlib.sha256(b).hexdigest() for b in (old, new)),
                         boundary.APP_ENTRY_SOURCES[name])
        target = self.root / name
        target.parent.mkdir(parents=True)
        target.write_bytes(old)
        self.git("add", name)
        self.git("commit", "-qm", "approved independent project")
        base = boundary.tree(self.root, self.checkpoint)
        source = {name: boundary.APP_ENTRY_SOURCES[name]}
        def verify():
            head = boundary.tree(self.root, "HEAD")
            index = boundary.tree(self.root, self.git("write-tree").strip())
            boundary.verify_source_generation(self.root, head, index, base, source, "distribution project")
        target.write_bytes(new)
        verify()
        target.write_bytes(new.replace(b"CURRENT_PROJECT_VERSION = 260;", b"CURRENT_PROJECT_VERSION = 261;", 1))
        with self.assertRaisesRegex(ValueError, "working-tree"):
            verify()
        self.git("add", name)
        target.write_bytes(new)
        with self.assertRaisesRegex(ValueError, "staged"):
            verify()
        self.git("commit", "-qm", "unapproved build number")
        self.git("add", name)
        with self.assertRaisesRegex(ValueError, "committed"):
            verify()

    def rest_text_fixture(self):
        # Include both previous atomic pairs and an independent startup pair.
        query = ("app/HTTP.swift", "app/HTTPTests.swift")
        package = ("app/Package.swift", "app/verify.sh")
        startup = ("app/Entry.swift", "app/LocalView.swift")
        before = {name: b"original " + name.encode() for name in query + package + startup + ("app/Storage.swift", "app/AuthTests.swift")}
        def write(files):
            for name, contents in files.items():
                path = self.root / name
                if contents is None:
                    path.unlink(missing_ok=True)
                else:
                    path.write_bytes(contents)
        write(before)
        (self.root / package[1]).chmod(0o755)
        self.git("add", "app")
        self.git("commit", "-qm", "historical Swift source baseline")
        self.checkpoint = self.git("rev-parse", "HEAD").strip()
        before_tree = boundary.tree(self.root, self.checkpoint)
        earlier = {name: b"reviewed " + name.encode() for name in query + package + startup}
        write(earlier)
        self.git("add", "app")
        self.git("commit", "-qm", "reviewed query, package and startup")
        parent = self.git("rev-parse", "HEAD").strip()
        parent_tree = boundary.tree(self.root, parent)
        def pair(names):
            reviewed = {}
            for name in names:
                origin = boundary.blob_state(self.root, before_tree[name])
                reviewed[name] = {"origin": origin, "approved": [origin, boundary.blob_state(self.root, parent_tree[name])]}
            return {"parentCommit": self.checkpoint, "parentTree": self.git("rev-parse", self.checkpoint + "^{tree}").strip(),
                    "reviewedFiles": reviewed}
        additional = "app/Dispatch.swift"
        after = {name: b"durable " + name.encode() for name in query + (package[0], "app/Storage.swift", additional)}
        previous = {name: earlier.get(name, before.get(name)) for name in after}
        def pin(name, value):
            overlay = patch.object(boundary, name, value)
            overlay.start()
            self.addCleanup(overlay.stop)
        pin("COMPOSER_INPUT_PARENT", parent)
        pin("COMPOSER_INPUT_TREE", self.git("rev-parse", parent + "^{tree}").strip())
        pin("COMPOSER_INPUT_SOURCES", {"app/Composer.swift": hashlib.sha256(b"reviewed text input").hexdigest()})
        pin("PERSONAL_PEER_PARENT", parent)
        pin("PERSONAL_PEER_PARENT_TREE", self.git("rev-parse", parent + "^{tree}").strip())
        pin("PERSONAL_PEER_SOURCES", {})
        pin("ATTACHMENT_PARENT", parent)
        pin("ATTACHMENT_PARENT_TREE", self.git("rev-parse", parent + "^{tree}").strip())
        pin("ATTACHMENT_SOURCES", {})
        pin("ATTACHMENT_DISPATCH_SOURCES", {})
        pin("E2EE_DECEMBER_ARTIFACTS", {})
        pin("CHECKPOINT", self.checkpoint)
        pin("APP_ENTRY_PARENT", self.checkpoint)
        pin("PHASE16_PARENT", parent)
        pin("AUTH_PRESENTATION_TEST_SOURCES", {"app/AuthTests.swift": hashlib.sha256(b"observed completion").hexdigest()})
        pin("APP_ENTRY_SOURCES", {name: hashlib.sha256(earlier[name]).hexdigest() for name in startup})
        pin("REST_TEXT_PARENT", parent)
        pin("REST_TEXT_PARENT_TREE", self.git("rev-parse", parent + "^{tree}").strip())
        pin("REST_TEXT_SOURCES", {name: hashlib.sha256(body).hexdigest() for name, body in after.items()})
        query_review, package_review = pair(query), pair(package)
        pin("networking_query_approval", lambda: query_review)
        pin("app_package_approval", lambda: package_review)
        return write, before, earlier, previous, after

    def test_complete_rest_text_generations_can_be_in_different_git_views(self):
        write, _, _, previous, after = self.rest_text_fixture()
        self.check()
        write(after)
        self.check()
        self.git("add", "app")
        write(previous)
        self.check()
        self.git("commit", "-qm", "complete reviewed REST source")
        self.check()
        write(after)
        self.check()

    def test_authenticated_presentation_test_transition_checks_all_three_views(self):
        write, *_ = self.rest_text_fixture()
        name = "app/AuthTests.swift"
        reviewed = {name: b"observed completion"}
        write(reviewed)
        self.check()
        (self.root / name).chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed auth presentation test working-tree"):
            self.check()
        (self.root / name).chmod(0o644)
        write({name: b"unreviewed"})
        self.git("add", name)
        write(reviewed)
        with self.assertRaisesRegex(ValueError, "Unreviewed auth presentation test staged"):
            self.check()
        self.git("commit", "-qm", "unreviewed test")
        self.git("add", name)
        with self.assertRaisesRegex(ValueError, "Unreviewed auth presentation test committed"):
            self.check()

    def test_partial_rest_text_merge_in_index_and_commit_cannot_hide_behind_worktree(self):
        write, _, _, previous, after = self.rest_text_fixture()
        write(after)
        self.git("add", "app")
        name = "app/Package.swift"
        write({name: previous[name]})
        with self.assertRaisesRegex(ValueError, "Mixed REST text generation in working-tree"):
            self.check()
        self.git("add", name)
        write({name: after[name]})
        with self.assertRaisesRegex(ValueError, "Mixed REST text generation in staged"):
            self.check()
        self.git("commit", "-qm", "incomplete simulated merge")
        self.git("add", name)
        with self.assertRaisesRegex(ValueError, "Mixed REST text generation in committed"):
            self.check()

    def test_exact_personal_peer_generation_rejects_mixed_index_and_altered_worktree(self):
        write, _, _, _, after = self.rest_text_fixture()
        write(after)
        self.git("add", "app")
        self.git("commit", "-qm", "complete reviewed REST source")
        origin = self.git("rev-parse", "HEAD").strip()
        overlay = {"app/source.swift": b"verified personal peer", "app/peer-tests.swift": b"wrong chat test"}
        hashes = {name: hashlib.sha256(data).hexdigest() for name, data in overlay.items()}
        with patch.multiple(boundary, PERSONAL_PEER_PARENT=origin, PERSONAL_PEER_SOURCES=hashes,
                            PERSONAL_PEER_PARENT_TREE=self.git("rev-parse", "HEAD^{tree}").strip()):
            write(overlay)
            self.check()
            self.git("add", "app/source.swift")
            with self.assertRaisesRegex(ValueError, "Mixed personal chat participants generation in staged"):
                self.check()
            self.git("add", "app/peer-tests.swift")
            write({"app/source.swift": b"wrong bytes"})
            with self.assertRaisesRegex(ValueError, "Unreviewed personal chat participants working-tree"):
                self.check()
            write(overlay)
            self.git("commit", "-qm", "complete verified personal participants")
            self.check()

    def test_attachment_projection_preserves_rest_atomicity_and_rejects_mixed_views(self):
        write, _, _, previous, after = self.rest_text_fixture()
        write(after)
        self.git("add", "app")
        self.git("commit", "-qm", "complete REST source")
        origin = self.git("rev-parse", "HEAD").strip()
        overlay = {"app/Storage.swift": b"attachment logic", "app/source.swift": b"attachment tests"}
        hashes = {name: hashlib.sha256(data).hexdigest() for name, data in overlay.items()}
        with patch.multiple(boundary, ATTACHMENT_PARENT=origin, ATTACHMENT_SOURCES=hashes,
                            ATTACHMENT_PARENT_TREE=self.git("rev-parse", "HEAD^{tree}").strip()):
            write(overlay)
            self.check()
            self.git("add", "app/Storage.swift")
            with self.assertRaisesRegex(ValueError, "Mixed attachment receipts generation in staged"):
                self.check()
            self.git("add", "app/source.swift")
            write({"app/Package.swift": previous["app/Package.swift"]})
            with self.assertRaisesRegex(ValueError, "Mixed REST text generation in working-tree"):
                self.check()
            write(after)
            with self.assertRaisesRegex(ValueError, "Mixed attachment receipts generation in working-tree"):
                self.check()
            write(overlay)
            self.git("commit", "-qm", "complete attachment source")
            self.check()
            self.git("restore", "--source", origin, "--", "app")
            write(previous)
            self.check()

    def test_attachment_dispatch_requires_the_complete_generation_in_each_git_view(self):
        write, _, _, _, rest = self.rest_text_fixture()
        write(rest)
        self.git("add", "app")
        self.git("commit", "-qm", "complete REST source")
        receipt_parent = self.git("rev-parse", "HEAD").strip()
        receipt_tree = self.git("rev-parse", "HEAD^{tree}").strip()
        receipts = {"app/Storage.swift": b"persisted receipt", "app/Receipt.swift": b"receipt check"}
        dispatch = {"app/Storage.swift": b"durable attachment", "app/HTTP.swift": b"fenced upload",
                    "app/Attachment.swift": b"attachment session"}
        def hashes(files):
            return {name: hashlib.sha256(data).hexdigest() for name, data in files.items()}
        with patch.multiple(boundary, ATTACHMENT_PARENT=receipt_parent, ATTACHMENT_PARENT_TREE=receipt_tree,
                            ATTACHMENT_SOURCES=hashes(receipts)):
            write(receipts)
            self.git("add", "app")
            self.git("commit", "-qm", "complete attachment receipts")
            with patch.multiple(boundary, ATTACHMENT_DISPATCH_PARENT=self.git("rev-parse", "HEAD").strip(),
                                ATTACHMENT_DISPATCH_TREE=self.git("rev-parse", "HEAD^{tree}").strip(),
                                ATTACHMENT_DISPATCH_SOURCES=hashes(dispatch)):
                self.check()
                write(dispatch)
                self.check()
                name = "app/Storage.swift"
                write({name: receipts[name]})
                with self.assertRaisesRegex(ValueError, "Mixed attachment dispatch generation in working-tree"):
                    self.check()
                self.git("add", "app")
                write(dispatch)
                with self.assertRaisesRegex(ValueError, "Mixed attachment dispatch generation in staged"):
                    self.check()
                self.git("commit", "-qm", "partially staged dispatch")
                self.git("add", name)
                with self.assertRaisesRegex(ValueError, "Mixed attachment dispatch generation in committed"):
                    self.check()
                self.git("commit", "-qm", "complete dispatch")
                self.check()
                write({"app/Receipt.swift": b"altered receipt"})
                with self.assertRaisesRegex(ValueError, "Unreviewed attachment receipts working-tree"):
                    self.check()

    def test_exact_rest_text_modes_and_adjacent_files_remain_protected(self):
        write, _, _, _, after = self.rest_text_fixture()
        write(after)
        added = self.root / "app/Dispatch.swift"
        added.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed REST text working-tree"):
            self.check()
        self.git("add", "app")
        added.chmod(0o644)
        with self.assertRaisesRegex(ValueError, "Unreviewed REST text staged"):
            self.check()
        self.git("add", str(added))
        (self.root / "LICENSE").write_text("unreviewed neighbor")
        with self.assertRaisesRegex(ValueError, "working-tree"):
            self.check()
        self.git("restore", "LICENSE")
        write({"app/DispatchExtra.swift": b"unapproved sibling"})
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_rest_text_projection_preserves_previous_package_query_and_startup_pairs(self):
        write, before, earlier, previous, after = self.rest_text_fixture()
        write(after)
        self.git("add", "app")
        self.git("commit", "-qm", "reviewed whole REST generation")
        self.check()
        write({"app/verify.sh": before["app/verify.sh"]})
        with self.assertRaisesRegex(ValueError, "Mixed App package .*working-tree"):
            self.check()
        write({"app/verify.sh": earlier["app/verify.sh"], "app/Entry.swift": before["app/Entry.swift"]})
        with self.assertRaisesRegex(ValueError, "Mixed independent app"):
            self.check()
        write({"app/Entry.swift": earlier["app/Entry.swift"]})
        write(previous)
        write({"app/HTTPTests.swift": before["app/HTTPTests.swift"]})
        with self.assertRaisesRegex(ValueError, "Mixed Networking query .*working-tree"):
            self.check()

    def test_additive_untracked_staged_and_committed_paths_accept(self):
        core = self.core_fixture()
        self.check()
        self.git("add", "nexus-core")
        self.check()
        self.git("commit", "-qm", "add independent core fixture")
        self.check()
        boundary.check_core_sources(core)

    def test_existing_worktree_edit_and_deletion_reject(self):
        path = self.root / "app/source.swift"
        path.write_text("let changed = true\n")
        with self.assertRaisesRegex(ValueError, "working-tree"):
            self.check()
        path.unlink()
        with self.assertRaisesRegex(ValueError, "working-tree"):
            self.check()

    def test_staged_edit_cannot_hide_behind_restored_worktree(self):
        path = self.root / "app/source.swift"
        original = path.read_text()
        path.write_text("let changed = true\n")
        self.git("add", "app/source.swift")
        path.write_text(original)
        with self.assertRaisesRegex(ValueError, "staged"):
            self.check()

    def test_committed_edit_cannot_hide_behind_staged_revert(self):
        path = self.root / "app/source.swift"
        original = path.read_text()
        path.write_text("let changed = true\n")
        self.git("add", "app/source.swift")
        self.git("commit", "-qm", "forbidden app change")
        path.write_text(original)
        self.git("add", "app/source.swift")
        with self.assertRaisesRegex(ValueError, "committed"):
            self.check()

    def test_outside_new_file_and_prefix_lookalike_reject(self):
        for name in ("app/new.swift", "nexus-core-escape.rs"):
            path = self.root / name
            path.write_text("unapproved")
            with self.assertRaisesRegex(ValueError, "outside migration"):
                self.check()
            path.unlink()

    def test_hidden_assume_unchanged_and_permissions_reject(self):
        self.git("update-index", "--assume-unchanged", "app/source.swift")
        with self.assertRaisesRegex(ValueError, "hidden"):
            self.check()
        self.git("update-index", "--no-assume-unchanged", "app/source.swift")
        (self.root / "app/source.swift").chmod(0o755)
        with self.assertRaisesRegex(ValueError, "working-tree"):
            self.check()

    def test_native_dirty_source_accepts_but_gitlink_move_rejects(self):
        native = self.root / "native"
        native.mkdir()

        def native_git(*arguments):
            return subprocess.check_output(["git", *arguments], cwd=native, stderr=subprocess.PIPE).decode()

        native_git("init", "-q")
        native_git("config", "user.name", "Boundary test")
        native_git("config", "user.email", "boundary@example.invalid")
        source = native / "native.swift"
        source.write_text("upstream\n")
        native_git("add", ".")
        native_git("commit", "-qm", "upstream fixture")
        self.git("add", "native")
        self.git("commit", "-qm", "pinned native fixture")
        self.checkpoint = self.git("rev-parse", "HEAD").strip()
        source.write_text("expected local integration patch\n")
        self.check()
        native_git("add", ".")
        native_git("commit", "-qm", "unapproved pin change")
        with self.assertRaisesRegex(ValueError, "working-tree|submodule moved"):
            self.check()
        self.git("add", "native")
        with self.assertRaisesRegex(ValueError, "staged"):
            self.check()

    def test_old_path_dependency_build_script_and_source_include_reject(self):
        core = self.core_fixture()
        manifest = core / "Cargo.toml"
        original = manifest.read_text()
        for table in ("dev-dependencies", "build-dependencies", "target.'cfg(unix)'.build-dependencies"):
            manifest.write_text(original + f'\n[{table}]\nlegacy = {{ path = "../old-core" }}\n')
            with self.subTest(table=table), self.assertRaisesRegex(ValueError, "dependencies"):
                boundary.check_core_sources(core)
        manifest.write_text(original)
        for replacement in ('{ path = "../legacy" }', '{ git = "https://example.invalid/legacy" }'):
            manifest.write_text(original.replace('"=0.4.3"', replacement))
            with self.subTest(replacement=replacement), self.assertRaisesRegex(ValueError, "dependencies"):
                boundary.check_core_sources(core)
        manifest.write_text(original)
        build = core / "build.rs"
        build.write_text("fn main() {}")
        with self.assertRaisesRegex(ValueError, "build script"):
            boundary.check_core_sources(core)
        build.unlink()
        (core / "src/lib.rs").write_text('#![forbid(unsafe_code)]\ninclude!("../../old/source.rs");')
        with self.assertRaisesRegex(ValueError, "external-source"):
            boundary.check_core_sources(core)
        (core / "src/lib.rs").write_text('#![forbid(unsafe_code)]\n#[cfg_attr(target_os="ios", path="../../old/source.rs")] mod old;')
        with self.assertRaisesRegex(ValueError, "external-source"):
            boundary.check_core_sources(core)

    def test_unsafe_ffi_and_ambient_io_reject(self):
        core = self.core_fixture()
        for source in ('unsafe fn f() {}', 'extern "C" { fn old(); }', 'use std::fs;', 'use std::{collections::BTreeMap, net::TcpStream};'):
            (core / "src/lib.rs").write_text("#![forbid(unsafe_code)]\n" + source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_core_sources(core)

    def test_self_workspace_accepts_and_legacy_workspace_member_rejects(self):
        core = self.core_fixture()
        manifest = core / "Cargo.toml"
        original = manifest.read_text()
        manifest.write_text(original + '\n[workspace]\nmembers = ["."]\nresolver = "3"\n')
        boundary.check_core_sources(core)
        manifest.write_text(original + '\n[workspace]\nmembers = [".", "../legacy"]\nresolver = "3"\n')
        with self.assertRaisesRegex(ValueError, "workspace"):
            boundary.check_core_sources(core)

    def test_symlink_escape_and_external_lock_package_reject(self):
        core = self.core_fixture()
        link = core / "src/old.rs"
        link.symlink_to(self.root / "app/source.swift")
        with self.assertRaisesRegex(ValueError, "symlink"):
            boundary.check_core_sources(core)
        link.unlink()
        with (core / "Cargo.lock").open("a") as lock:
            lock.write('\n[[package]]\nname = "legacy"\nversion = "1.0.0"\n')
        with self.assertRaisesRegex(ValueError, "Lockfile"):
            boundary.check_core_sources(core)

    def test_comment_and_string_tokens_are_not_code(self):
        core = self.core_fixture()
        (core / "src/lib.rs").write_text('''#![forbid(unsafe_code)]
/* no unsafe /* extern */ implementation */
pub const DOCUMENTED: &str = r##"unsafe extern include!(\"old.rs\")"##;
''')
        boundary.check_core_sources(core)

    def test_approved_dependency_versions_features_and_lock_are_exact(self):
        core = self.core_fixture()
        boundary.check_core_sources(core)
        manifest = core / "Cargo.toml"
        original = manifest.read_text()
        for old, new in (('"=0.40.2"', '"0.40"'), ('["bundled"]', '["bundled", "load_extension"]'),
                         ('["derive"]', '[]'), ('"=0.4.3"', '{ version = "=0.4.3", optional = true }'),
                         ('"=1.13.3"', '"1"'), ('"=0.10.9"', '{ version = "=0.10.9", features = ["asm"] }')):
            manifest.write_text(original.replace(old, new))
            with self.subTest(new=new), self.assertRaisesRegex(ValueError, "dependencies"):
                boundary.check_core_sources(core)
        manifest.write_text(original)
        lock = core / "Cargo.lock"
        original_lock = lock.read_text()
        for text in (original_lock.replace("checksum = \"", "checksum = \"a", 1),
                     original_lock.replace(boundary.REGISTRY, "git+https://example.invalid/old", 1)):
            lock.write_text(text)
            with self.assertRaisesRegex(ValueError, "Lockfile"):
                boundary.check_core_sources(core)
        lock.write_text(original_lock)

    def test_storage_effects_are_confined_and_tests_have_narrow_extra_capabilities(self):
        core = self.core_fixture()
        storage = core / "src/storage.rs"
        storage.write_text("use std::{fs::File, path::Path, io::Error}; use fs2::FileExt; use rusqlite::Connection;")
        boundary.check_core_sources(core)
        for path in (core / "src/feed.rs", core / "src/feed_repository.rs"):
            path.write_text(storage.read_text())
            with self.assertRaisesRegex(ValueError, "effect|inside storage"):
                boundary.check_core_sources(core)
            path.unlink()
        tests = core / "tests"
        tests.mkdir()
        fixture = tests / "storage_crash.rs"
        fixture.write_text("use std::{fs, env, process::Command, thread};")
        boundary.check_core_sources(core)
        fixture.rename(tests / "feed_contract.rs")
        with self.assertRaisesRegex(ValueError, "effect"):
            boundary.check_core_sources(core)
        (tests / "feed_contract.rs").unlink()
        storage.write_text("use std::process::Command;")
        with self.assertRaisesRegex(ValueError, "effect"):
            boundary.check_core_sources(core)
        storage.write_text("use rusqlite::Connection;")
        boundary.check_core_sources(core)
        (core / "src/feed_repository.rs").write_text("use rusqlite::Connection;")
        with self.assertRaisesRegex(ValueError, "inside storage"):
            boundary.check_core_sources(core)

    def test_process_identity_is_limited_to_the_ownership_guard_module(self):
        for source in ("let pid = std::process::id();",
                       "let pid = std :: process :: id ( );"):
            boundary.check_rust_effects(source, Path("src/storage.rs"))
            for path in ("src/feed.rs", "src/server/auth.rs", "src/storage/messaging.rs"):
                with self.subTest(source=source, path=path), self.assertRaisesRegex(ValueError, "effect"):
                    boundary.check_rust_effects(source, Path(path))
        for source in ("use std::process::id;", "use std::{process::id};",
                       "use std::process as process;", "use std::process::*;",
                       "let f = std::process::id;", "std::process::id(1);",
                       "std::process::exit(0);", "std::process::abort();",
                       "std::process::Command::new(command);", "std::env::var(key);",
                       "std::thread::spawn(worker);",
                       "std::process::id(); std::process::exit(0);"):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, "effect"):
                boundary.check_rust_effects(source, Path("src/storage.rs"))

    def test_network_root_alias_and_environment_expansion_stay_forbidden(self):
        for path in (Path("src/storage.rs"), Path("tests/storage_crash.rs"), Path("src/feed.rs")):
            for source in ("use std::net::TcpStream;", "use std::{net::TcpStream};",
                           "use std::os::unix::net::UnixStream;", "use std as ambient;",
                           "use std::*;", 'let root = env!("HOME");', 'let root = option_env!("HOME");'):
                with self.subTest(path=path, source=source), self.assertRaises(ValueError):
                    boundary.check_rust_effects(source, path)
        boundary.check_rust_effects("use std::os::unix::fs::OpenOptionsExt;", Path("src/storage.rs"))

    def test_source_path_attribute_but_not_ordinary_path_binding_is_forbidden(self):
        core = self.core_fixture()
        (core / "src/storage.rs").write_text('fn path() { let path = "/synthetic/test.db"; }')
        boundary.check_core_sources(core)
        (core / "src/storage.rs").write_text('#[path = "../../legacy.rs"] mod old;')
        with self.assertRaisesRegex(ValueError, "external-source"):
            boundary.check_core_sources(core)

    def metadata_fixture(self):
        core = self.core_fixture()
        registry = tempfile.TemporaryDirectory(prefix="nexus-registry-fixture-")
        self.addCleanup(registry.cleanup)
        dependency = Path(registry.name) / "fixture-dependency"
        dependency.mkdir()
        manifest = dependency / "Cargo.toml"
        manifest.write_text('[package]\nname="fixture-dependency"\nversion="1.0.0"\n')
        build = dependency / "build.rs"
        build.write_text("fn main() {}")
        external = {"id": "fixture-dependency@1.0.0", "name": "fixture-dependency", "version": "1.0.0",
                    "source": boundary.REGISTRY, "license": "MIT", "manifest_path": str(manifest),
                    "targets": [{"kind": ["custom-build"], "name": "build-script-build", "src_path": str(build)}]}
        local = {"id": "nexus-core@0.1.0", "name": "nexus-core", "version": "0.1.0", "source": None,
                 "manifest_path": str(core / "Cargo.toml"),
                 "targets": [{"kind": ["rlib", "staticlib"], "src_path": str(core / "src/lib.rs")}]}
        metadata = {"workspace_root": str(core), "workspace_members": [local["id"]], "packages": [local, external]}
        approval = {"packages": [{"name": external["name"], "version": external["version"], "source": external["source"],
                                  "license": "MIT", "manifestSHA256": boundary.sha256(manifest),
                                  "buildTargets": [{"kind": ["custom-build"], "name": "build-script-build",
                                                    "path": "build.rs", "sha256": boundary.sha256(build)}]}]}
        return core, metadata, approval, build

    def test_metadata_accepts_only_recorded_registry_graph_and_build_targets(self):
        core, metadata, approval, build = self.metadata_fixture()
        boundary.validate_cargo_metadata(core, metadata, approval)
        for change in ("source", "version", "extra", "missing", "custom-build", "escape"):
            altered = copy.deepcopy(metadata)
            if change == "source":
                altered["packages"][1]["source"] = "git+https://example.invalid/old"
            elif change == "version":
                altered["packages"][1]["version"] = "2.0.0"
            elif change == "extra":
                altered["packages"].append(copy.deepcopy(altered["packages"][1]))
            elif change == "missing":
                altered["packages"].pop()
            elif change == "custom-build":
                altered["packages"][0]["targets"].append({"kind": ["custom-build"], "src_path": str(core / "build.rs")})
            elif change == "escape":
                altered["packages"][0]["targets"][0]["src_path"] = str(self.root / "app/source.swift")
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_cargo_metadata(core, altered, approval)
        build.write_text("fn main() { panic!(); }")
        with self.assertRaisesRegex(ValueError, "build script"):
            boundary.validate_cargo_metadata(core, metadata, approval)

    def test_approval_record_and_immutable_baseline_digests_match(self):
        approval = boundary.approved_dependencies()
        self.assertEqual(len(approval["packages"]), 56)
        root = Path(__file__).resolve().parents[1]
        self.assertEqual(boundary.sha256(root / "nexus-migration/baseline.json"), boundary.BASELINE_SHA256)
        self.assertEqual(boundary.sha256(root / "nexus-core/Cargo.lock"), approval["lockSHA256"])
        self.assertTrue(all(p["source"] == boundary.REGISTRY for p in approval["packages"]))
        self.assertEqual(self.real_phase4_approval()["schemaVersion"], 1)
        self.assertEqual(self.real_phase5_approval()["previousApprovalSHA256"], boundary.PHASE4_SHA256)
        self.assertEqual(boundary.sha256(root / "nexus-migration/approved-dependencies.json"), boundary.DEPENDENCIES_SHA256)
        self.assertEqual(boundary.sha256(root / "nexus-migration/phase3-approval.json"), boundary.PHASE3_SHA256)


    def review(self, name, after, *, deletion=False):
        original = boundary.working_state(self.root / name)
        states = [original]
        if after is not None:
            states.append({"mode": "100644", "sha256": hashlib.sha256(after).hexdigest()})
        if deletion:
            states.append(None)
        self.phase4["reviewedFiles"][name] = {
            "origin": original, "approved": states, "reason": "Synthetic explicitly reviewed change"
        }

    def test_phase4_exact_edit_accepts_all_git_states(self):
        name = "app/source.swift"
        after = b"let reviewed = true\n"
        self.review(name, after)
        self.check()
        (self.root / name).write_bytes(after)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "reviewed adapter fixture")
        self.check()

    def test_phase4_exact_addition_does_not_open_prefix(self):
        name = "app/adapter.swift"
        after = b"let adapter = true\n"
        self.review(name, after)
        (self.root / name).write_bytes(after)
        self.check()
        self.git("add", name)
        self.git("commit", "-qm", "reviewed new adapter fixture")
        self.check()
        (self.root / "app/adapter2.swift").write_bytes(after)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase4_deletion_requires_exact_existing_path_and_origin(self):
        name = "app/source.swift"
        self.review(name, None)
        (self.root / name).unlink()
        with self.assertRaisesRegex(ValueError, "working-tree"):
            self.check()
        self.phase4["reviewedFiles"][name]["approved"].append(None)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "reviewed legacy retirement fixture")
        self.check()
        (self.root / "LICENSE").unlink()
        with self.assertRaisesRegex(ValueError, "working-tree"):
            self.check()

    def test_phase4_unreviewed_staged_or_committed_bytes_cannot_be_hidden(self):
        name = "app/source.swift"
        after = b"let reviewed = true\n"
        self.review(name, after)
        path = self.root / name
        path.write_bytes(b"let surprise = true\n")
        self.git("add", name)
        path.write_bytes(after)
        with self.assertRaisesRegex(ValueError, "staged"):
            self.check()
        self.git("commit", "-qm", "unapproved fixture")
        self.git("add", name)
        with self.assertRaisesRegex(ValueError, "committed"):
            self.check()

    def test_phase4_mode_symlink_and_hidden_index_bits_stay_protected(self):
        name = "app/source.swift"
        self.review(name, b"let reviewed = true\n")
        path = self.root / name
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "working-tree"):
            self.check()
        path.chmod(0o644)
        self.git("update-index", "--assume-unchanged", name)
        with self.assertRaisesRegex(ValueError, "hidden"):
            self.check()
        self.git("update-index", "--no-assume-unchanged", name)
        path.unlink()
        path.symlink_to("../LICENSE")
        with self.assertRaisesRegex(ValueError, "working-tree"):
            self.check()

    def test_phase4_origin_cannot_be_rebased_to_changed_app(self):
        name = "app/source.swift"
        (self.root / name).write_bytes(b"let unreviewed = true\n")
        self.review(name, None)
        with self.assertRaisesRegex(ValueError, "immutable checkpoint"):
            self.check()

    def test_phase4_extra_ffi_module_remains_safe_and_effect_free(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/document.rs"
        path.write_text("pub fn project() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase4["ffiSourceModules"] = ["src/document.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("unsafe fn project() {}", "use std::fs;", "use std::net;", "use rusqlite::Connection;"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_server_auth_ffi_addition_keeps_the_existing_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        for name in ("src/server_auth.rs", "src/server_durable_auth.rs"):
            path = ffi / name
            path.write_text("use nexus_core::server::auth::AuthFlow; pub fn decode() {}")
            boundary.check_ffi_sources(ffi, approval)
            for source in ("unsafe fn decode() {}", "use std::fs;", "use std::net;",
                           "use std::process;", "use std::env;", "use rusqlite::Connection;"):
                path.write_text(source)
                with self.subTest(path=name, source=source), self.assertRaises(ValueError):
                    boundary.check_ffi_sources(ffi, approval)
            path.unlink()
        (ffi / "src/server_network.rs").write_text("pub fn decode() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)

    def test_phase5_approval_cannot_expand_ui_dependencies_or_runtime_authority(self):
        approved = self.real_phase5_approval()
        for key, value in (("reviewedFiles", {"app/source.swift": {}}),
                           ("ffiSourceModules", ["src/messaging.rs"]),
                           ("dependencyApprovalSHA256", "0" * 64),
                           ("previousApprovalSHA256", "0" * 64),
                           ("parentCommit", None), ("parentTree", "0" * 40),
                           ("runtimeAuthority", "new messaging"), ("serverActivation", True),
                           ("scope", ""), ("extraEscape", True)):
            altered = {**approved, key: value}
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase5_approval(altered)

    def test_phase5_pins_current_ui_even_when_an_old_phase4_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        original = path.read_bytes()
        after = b"let reviewed = true\n"
        self.review(name, after)
        path.write_bytes(after)
        self.git("add", name)
        self.git("commit", "-qm", "P4 integrated UI fixture")
        parent = self.git("rev-parse", "HEAD").strip()
        self.phase5.update(parentCommit=parent, parentTree=self.git("rev-parse", parent + "^{tree}").strip())
        self.check()
        path.write_bytes(original)
        with self.assertRaisesRegex(ValueError, "P5 protected working-tree"):
            self.check()
        self.git("add", name)
        path.write_bytes(after)
        with self.assertRaisesRegex(ValueError, "P5 protected staged"):
            self.check()
        self.git("commit", "-qm", "unexpected reversion of P4 UI")
        self.git("add", name)
        with self.assertRaisesRegex(ValueError, "P5 protected committed"):
            self.check()

    def test_phase5_safe_draft_module_does_not_allow_neighbours_or_effects(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/messaging_draft.rs"
        path.write_text("pub fn draft() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase5["ffiSourceModules"] = ["src/messaging_draft.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("unsafe fn draft() {}", "use std::fs;", "use std::net;",
                       "use std::thread;", "use std::process;", "use rusqlite::Connection;",
                       'include!("../../legacy.rs");'):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)
        path.write_text("pub fn draft() {}")
        (ffi / "src/messaging.rs").write_text("pub fn other() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)

    def test_phase5_draft_storage_keeps_filesystem_out_of_domain(self):
        core = self.core_fixture()
        storage = core / "src/storage/messaging_drafts.rs"
        storage.parent.mkdir()
        storage.write_text("use std::{fs::File, path::Path}; use rusqlite::Connection;")
        boundary.check_core_sources(core)
        domain = core / "src/messaging_draft.rs"
        domain.write_text(storage.read_text())
        with self.assertRaisesRegex(ValueError, "effect|inside storage"):
            boundary.check_core_sources(core)

    def test_phase6_approval_cannot_expand_ui_writers_dependencies_or_remove_source(self):
        approved = self.real_phase6_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase6_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/ChatController.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]["approved"].append(None)
            else:
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase6_approval(altered)

    def test_phase6_exact_overlay_does_not_allow_neighbours_wrong_bytes_or_origin(self):
        name = "app/source.swift"
        path = self.root / name
        before = boundary.working_state(path)
        after_bytes = b"let readOnlyExport = true\n"
        after = {"mode": "100644", "sha256": hashlib.sha256(after_bytes).hexdigest()}
        self.phase5.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip())
        self.phase6.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": before, "approved": [before, after]}})
        self.check()
        path.write_bytes(after_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "exact reviewed export hook fixture")
        self.check()
        path.write_text("let unexpected = true\n")
        with self.assertRaisesRegex(ValueError, "Unreviewed P6 path state"):
            self.check()
        path.write_bytes(after_bytes)
        self.phase6["reviewedFiles"][name]["origin"] = after
        with self.assertRaisesRegex(ValueError, "P6 origin differs"):
            self.check()
        self.phase6["reviewedFiles"][name]["origin"] = before
        (self.root / "LICENSE").write_text("unexpected attribution removal")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase6_safe_messaging_module_retains_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/messaging.rs"
        path.write_text("pub fn messaging() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase6["ffiSourceModules"] = ["src/messaging.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("use std::fs;", "use std::net;", "use rusqlite::Connection;",
                       'include!("../../native.rs");', "unsafe fn messaging() {}"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_phase6_native_tree_delta_rejects_ui_neighbours_and_unreviewed_content(self):
        import check_native_phase6 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let readOnlyExport = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P6 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        (self.root / "LICENSE").write_text("unexpected UI neighbour fixture\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed native changes"):
            native.compare(before, after, records, self.root, self.root)

    def test_phase6_native_source_whitespace_checked_even_when_exact_bytes_reviewed(self):
        import check_native_phase6 as native
        path = self.root / "app/source.swift"
        path.write_text("let original = true\n    \nlet end = true\n")
        self.git("add", "app/source.swift")
        self.git("commit", "-qm", "upstream whitespace fixture")
        before = boundary.tree(self.root, "HEAD")
        origin = boundary.working_state(path)
        for trailing in (False, True):
            path.write_text("let original = true\n    \nlet end = true\nlet added = true" +
                            (" \n" if trailing else "\n"))
            approved = boundary.working_state(path)
            self.git("add", "app/source.swift")
            after = boundary.tree(self.root, self.git("write-tree").strip())
            records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
            if trailing:
                with self.assertRaisesRegex(ValueError, "Native source whitespace check failed"):
                    native.compare(before, after, records, self.root, self.root)
            else:
                self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])

    def test_phase6_native_working_tree_cannot_hide_source_or_mode_changes(self):
        import check_native_phase6 as native
        name = "app/source.swift"
        for flag in ("assume-unchanged", "skip-worktree"):
            self.git("update-index", "--" + flag, name)
            with self.subTest(flag=flag), self.assertRaisesRegex(ValueError, "Native path hidden"):
                native.unmasked_working_paths(self.root, self.checkpoint)
            self.git("update-index", "--no-" + flag, name)
        self.git("config", "core.filemode", "false")
        (self.root / name).chmod(0o755)
        self.assertIn(name, native.unmasked_working_paths(self.root, self.checkpoint))

    def test_phase7_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase7_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase7_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/ChatController.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]["approved"].append(None)
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]
                record["approved"].append({"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64})
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase7_approval(altered)

    def test_phase7_overlay_freezes_p6_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p6_bytes = b"let exported = true\n"
        p6_state = {"mode": "100644", "sha256": hashlib.sha256(p6_bytes).hexdigest()}
        p7_bytes = b"let journaled = true\n"
        p7_state = {"mode": "100644", "sha256": hashlib.sha256(p7_bytes).hexdigest()}
        self.phase6.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p6_state]}})
        path.write_bytes(p6_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P6 export fixture")
        self.phase7.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p6_state, "approved": [p6_state, p7_state]}})
        self.check()
        path.write_bytes(p7_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P7 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P7 path state"):
            self.check()
        path.write_bytes(p7_bytes)
        self.phase7["reviewedFiles"][name]["origin"] = p7_state
        with self.assertRaisesRegex(ValueError, "P7 origin differs"):
            self.check()
        self.phase7["reviewedFiles"][name]["origin"] = p6_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase7_new_reviewed_path_cannot_authorize_neighbour_or_mode_change(self):
        name = "app/journal.swift"
        body = b"let ownJournal = true\n"
        state = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase7.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": None, "approved": [None, state]}})
        path = self.root / name
        path.write_bytes(body)
        self.check()
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed P7 path state"):
            self.check()
        path.chmod(0o644)
        (self.root / "app/neighbour.swift").write_bytes(body)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase7_safe_journal_module_retains_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/native_journal.rs"
        path.write_text("pub fn replay() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase7["ffiSourceModules"] = ["src/native_journal.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("use std::fs;", "use std::net;", "use std::thread;", "use rusqlite::Connection;",
                       'include!("../../native.rs");', "unsafe fn replay() {}"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_phase7_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase7 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P7 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P7 native changes"):
            native.compare(before, after, records, self.root, self.root)

    def test_phase8_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase8_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase8_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/ChatController.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]["approved"].append(None)
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]
                record["approved"].append({"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64})
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase8_approval(altered)

    def test_phase8_overlay_freezes_p7_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p7_bytes = b"let exported = true\n"
        p7_state = {"mode": "100644", "sha256": hashlib.sha256(p7_bytes).hexdigest()}
        p8_bytes = b"let journaled = true\n"
        p8_state = {"mode": "100644", "sha256": hashlib.sha256(p8_bytes).hexdigest()}
        self.phase7.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p7_state]}})
        path.write_bytes(p7_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P7 export fixture")
        self.phase8.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p7_state, "approved": [p7_state, p8_state]}})
        self.check()
        path.write_bytes(p8_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P8 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P8 path state"):
            self.check()
        path.write_bytes(p8_bytes)
        self.phase8["reviewedFiles"][name]["origin"] = p8_state
        with self.assertRaisesRegex(ValueError, "P8 origin differs"):
            self.check()
        self.phase8["reviewedFiles"][name]["origin"] = p7_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase8_new_reviewed_path_cannot_authorize_neighbour_or_mode_change(self):
        name = "app/journal.swift"
        body = b"let ownJournal = true\n"
        state = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase8.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": None, "approved": [None, state]}})
        path = self.root / name
        path.write_bytes(body)
        self.check()
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed P8 path state"):
            self.check()
        path.chmod(0o644)
        (self.root / "app/neighbour.swift").write_bytes(body)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase8_does_not_relax_existing_ffi_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/native_journal.rs"
        path.write_text("pub fn replay() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase7["ffiSourceModules"] = ["src/native_journal.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("use std::fs;", "use std::net;", "use std::thread;", "use rusqlite::Connection;",
                       'include!("../../native.rs");', "unsafe fn replay() {}"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_phase8_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase8 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P8 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P8 native changes"):
            native.compare(before, after, records, self.root, self.root)

    def test_phase4_retirement_requires_complete_pinned_archive_and_absence(self):
        import json
        name = "lib/retired.dart"
        path = self.root / name
        path.parent.mkdir()
        path.write_bytes(b"void main() {}\n")
        self.git("add", name)
        self.git("commit", "-qm", "legacy archive fixture")
        self.checkpoint = self.git("rev-parse", "HEAD").strip()
        tag = "nexus-pre-feed-rust-20261021"
        self.git("tag", tag)
        self.review(name, None, deletion=True)
        self.phase4["parentCommit"] = self.checkpoint
        state = self.phase4["reviewedFiles"][name]["origin"]
        inventory = {"schemaVersion": 1, "state": "retired from active source; retained in archive tag",
                     "archiveTag": tag, "archiveCommit": self.checkpoint,
                     "trackedFileCount": 1, "dartFileCount": 1,
                     "paths": [{"path": name, **state, "gitBlob": self.git("rev-parse", f"{tag}:{name}").strip()}]}
        inventory_path = self.root / "nexus-migration/dart-retirement-inventory.json"
        inventory_path.parent.mkdir()
        inventory_path.write_text(json.dumps(inventory))
        self.phase4["legacyRetirement"] = {"inventory": str(inventory_path.relative_to(self.root)),
                                           "inventorySHA256": boundary.sha256(inventory_path)}
        with self.assertRaisesRegex(ValueError, "reappeared"):
            self.check()
        path.unlink()
        self.check()
        self.git("tag", "-f", tag, self.checkpoint + "^")
        with self.assertRaisesRegex(ValueError, "archive tag"):
            self.check()
        self.git("tag", "-f", tag, self.checkpoint)
        inventory_path.write_text(json.dumps({**inventory, "paths": []}))
        with self.assertRaisesRegex(ValueError, "inventory differs"):
            self.check()
        self.phase4["legacyRetirement"]["inventorySHA256"] = boundary.sha256(inventory_path)
        with self.assertRaisesRegex(ValueError, "incomplete"):
            self.check()

    def ffi_fixture(self):
        core = self.core_fixture()
        ffi = self.root / "nexus-core-ffi"
        (ffi / "src").mkdir(parents=True)
        real = Path(__file__).resolve().parents[1] / "nexus-core-ffi"
        for name in ("Cargo.toml", "Cargo.lock"):
            (ffi / name).write_bytes((real / name).read_bytes())
        (ffi / "src/lib.rs").write_text('mod engine; pub unsafe extern "C" fn call() {}')
        (ffi / "src/engine.rs").write_text('use std::{path::Path, sync::Mutex};')
        approval = dict(boundary.phase3_approval())
        approval["ffiManifestSHA256"] = boundary.sha256(ffi / "Cargo.toml")
        approval["ffiLockSHA256"] = boundary.sha256(ffi / "Cargo.lock")
        return ffi, approval

    def test_root_readme_projects_only_verified_bytes_across_git_views(self):
        path = self.root / "README.md"
        path.write_text("Historical guide")
        self.git("add", "README.md")
        self.git("commit", "-qm", "historical README")
        parent = self.git("rev-parse", "HEAD").strip()
        parent_tree = self.git("rev-parse", "HEAD^{tree}").strip()
        historical = boundary.tree(self.root, parent)
        original = boundary.working_state(path)
        updated = b"Windows development and Mac simulator guide"

        def project():
            committed = boundary.tree(self.root, "HEAD")
            index = boundary.tree(self.root, self.git("write-tree").strip())
            projection = boundary.project_root_readme(self.root, committed, index)
            self.assertEqual(projection, {"README.md": original})
            self.assertEqual(committed, historical)
            self.assertEqual(index, historical)

        with patch.multiple(boundary, README_PARENT=parent, README_PARENT_TREE=parent_tree,
                            README_SHA256=hashlib.sha256(updated).hexdigest()):
            path.write_bytes(updated)
            project()
            self.git("add", "README.md")
            self.git("commit", "-qm", "updated README")
            project()
            path.chmod(0o755)
            with self.assertRaisesRegex(ValueError, "root README working-tree"):
                project()
            path.chmod(0o644)
            path.write_text("Unreviewed")
            self.git("add", "README.md")
            path.write_bytes(updated)
            with self.assertRaisesRegex(ValueError, "root README staged"):
                project()
            self.git("commit", "-qm", "unreviewed README")
            self.git("add", "README.md")
            with self.assertRaisesRegex(ValueError, "root README committed"):
                project()

    def test_phase3_document_exact_hashes_accept_all_git_states(self):
        path = self.root / "README.md"
        before, after = b"Original navigation\n", b"Reviewed navigation\n"
        path.write_bytes(before)
        self.git("add", "README.md")
        self.git("commit", "-qm", "original navigation")
        self.checkpoint = self.git("rev-parse", "HEAD").strip()
        approval = {"reviewedDocuments": {"README.md": [hashlib.sha256(x).hexdigest() for x in (before, after)]}}
        with patch.object(boundary, "phase3_approval", return_value=approval):
            self.check()
            path.write_bytes(after)
            self.check()
            self.git("add", "README.md")
            self.check()
            self.git("commit", "-qm", "reviewed navigation")
            self.check()
            path.write_bytes(b"Unreviewed navigation")
            with self.assertRaisesRegex(ValueError, "Unreviewed"):
                self.check()
            self.git("add", "README.md")
            path.write_bytes(after)
            with self.assertRaisesRegex(ValueError, "Unreviewed"):
                self.check()

    def test_phase3_document_deletion_and_symlink_are_rejected(self):
        path = self.root / "README.md"
        path.write_bytes(b"Reviewed")
        self.git("add", "README.md")
        self.git("commit", "-qm", "original navigation")
        self.checkpoint = self.git("rev-parse", "HEAD").strip()
        approval = {"reviewedDocuments": {"README.md": [hashlib.sha256(b"Reviewed").hexdigest()]}}
        with patch.object(boundary, "phase3_approval", return_value=approval):
            path.unlink()
            with self.assertRaisesRegex(ValueError, "missing"):
                self.check()
            other = self.root / "app/content"
            other.write_bytes(b"Reviewed")
            path.symlink_to(other)
            with self.assertRaisesRegex(ValueError, "symlink"):
                self.check()

    def test_phase3_new_ffi_prefix_is_additive_and_core_stays_safe(self):
        ffi, approval = self.ffi_fixture()
        self.check()
        boundary.check_ffi_sources(ffi, approval)
        (self.root / "nexus-core/src/lib.rs").write_text('#![forbid(unsafe_code)]\nunsafe fn call() {}')
        with self.assertRaisesRegex(ValueError, "forbidden unsafe"):
            boundary.check_core_sources(self.root / "nexus-core")

    def test_phase3_ffi_manifest_lock_and_local_dependencies_are_exact(self):
        ffi, approval = self.ffi_fixture()
        for name in ("Cargo.toml", "Cargo.lock"):
            path = ffi / name
            original = path.read_bytes()
            path.write_bytes(original + b"\n# changed\n")
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "differs"):
                boundary.check_ffi_sources(ffi, approval)
            path.write_bytes(original)
        path = ffi / "Cargo.toml"
        path.write_text(path.read_text().replace('../nexus-core', '../old-core'))
        approval = copy.deepcopy(approval)
        approval["ffiManifestSHA256"] = boundary.sha256(path)
        with self.assertRaisesRegex(ValueError, "depend only"):
            boundary.check_ffi_sources(ffi, approval)

    def test_phase3_unsafe_is_confined_and_network_effects_are_rejected(self):
        ffi, approval = self.ffi_fixture()
        engine = ffi / "src/engine.rs"
        for source in ('unsafe fn call() {}', 'extern "C" {}', 'use std::fs;', 'use std::net::TcpStream;',
                       'use std::{collections::BTreeMap, process::Command};', 'use rusqlite::Connection;',
                       'include!("../../old/source.rs");', '#[path = "../../old.rs"] mod old;'):
            engine.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)
        engine.write_text('use std::path::Path;')
        tests = ffi / "tests"
        tests.mkdir()
        path = tests / "contract.rs"
        path.write_text('use std::{fs, env, process::Command, thread};')
        boundary.check_ffi_sources(ffi, approval)
        path.write_text('use std::net::TcpStream;')
        with self.assertRaisesRegex(ValueError, "effect"):
            boundary.check_ffi_sources(ffi, approval)

    def test_phase3_build_scripts_symlinks_and_unknown_modules_reject(self):
        ffi, approval = self.ffi_fixture()
        for name in ('build.rs', 'src/extra.rs'):
            path = ffi / name
            path.write_text('fn main() {}')
            with self.subTest(name=name), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)
            path.unlink()
        path = ffi / 'src/link.rs'
        path.symlink_to(self.root / 'app/source.swift')
        with self.assertRaisesRegex(ValueError, "symlink"):
            boundary.check_ffi_sources(ffi, approval)

    def test_phase3_source_tests_require_cfg_test_gate(self):
        ffi, approval = self.ffi_fixture()
        (ffi / 'src/tests.rs').write_text('use std::{fs, env, thread};')
        library = ffi / 'src/lib.rs'
        for declaration in ('', 'mod tests;', '#[cfg(debug_assertions)] mod tests;'):
            library.write_text('mod engine;\n' + declaration)
            with self.subTest(declaration=declaration), self.assertRaisesRegex(ValueError, 'cfg'):
                boundary.check_ffi_sources(ffi, approval)
        library.write_text('mod engine;\n#[cfg(test)] mod tests;')
        boundary.check_ffi_sources(ffi, approval)
        (ffi / 'src/tests.rs').write_text('unsafe fn fixture() {}')
        with self.assertRaisesRegex(ValueError, 'Unsafe'):
            boundary.check_ffi_sources(ffi, approval)

    def test_phase3_metadata_accepts_only_two_owned_packages(self):
        core, metadata, approval, build = self.metadata_fixture()
        ffi = self.root / "nexus-core-ffi"
        ffi.mkdir()
        package = {"id": "nexus-core-ffi@0.1.0", "name": "nexus-core-ffi", "version": "0.1.0", "source": None,
                   "manifest_path": str(ffi / "Cargo.toml"),
                   "targets": [{"kind": ["rlib", "staticlib"], "src_path": str(ffi / "src/lib.rs")}]}
        metadata["workspace_root"] = str(ffi)
        metadata["workspace_members"] = [package["id"]]
        metadata["packages"].append(package)
        boundary.validate_ffi_metadata(ffi, metadata, approval)
        for kind in ('extra', 'legacy', 'target', 'workspace'):
            altered = copy.deepcopy(metadata)
            if kind == 'extra':
                altered['packages'].append(copy.deepcopy(package))
            elif kind == 'legacy':
                altered['packages'][0]['manifest_path'] = str(self.root / 'old-core/Cargo.toml')
            elif kind == 'target':
                altered['packages'][-1]['targets'].append({'kind': ['custom-build'], 'src_path': str(ffi / 'build.rs')})
            else:
                altered['workspace_members'].append(metadata['packages'][0]['id'])
            with self.subTest(kind=kind), self.assertRaises(ValueError):
                boundary.validate_ffi_metadata(ffi, altered, approval)

    def test_phase9_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase9_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase9_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/ChatController.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]["approved"].append(None)
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]
                record["approved"].append({"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64})
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase9_approval(altered)

    def test_phase9_overlay_freezes_p8_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p8_bytes = b"let exported = true\n"
        p8_state = {"mode": "100644", "sha256": hashlib.sha256(p8_bytes).hexdigest()}
        p9_bytes = b"let journaled = true\n"
        p9_state = {"mode": "100644", "sha256": hashlib.sha256(p9_bytes).hexdigest()}
        self.phase8.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p8_state]}})
        path.write_bytes(p8_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P8 export fixture")
        self.phase9.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p8_state, "approved": [p8_state, p9_state]}})
        self.check()
        path.write_bytes(p9_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P9 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P9 path state"):
            self.check()
        path.write_bytes(p9_bytes)
        self.phase9["reviewedFiles"][name]["origin"] = p9_state
        with self.assertRaisesRegex(ValueError, "P9 origin differs"):
            self.check()
        self.phase9["reviewedFiles"][name]["origin"] = p8_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase9_new_reviewed_path_cannot_authorize_neighbour_or_mode_change(self):
        name = "app/journal.swift"
        body = b"let ownJournal = true\n"
        state = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase9.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": None, "approved": [None, state]}})
        path = self.root / name
        path.write_bytes(body)
        self.check()
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed P9 path state"):
            self.check()
        path.chmod(0o644)
        (self.root / "app/neighbour.swift").write_bytes(body)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase9_does_not_relax_existing_ffi_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/native_history.rs"
        path.write_text("pub fn replay() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase9["ffiSourceModules"] = ["src/native_history.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("use std::fs;", "use std::net;", "use std::thread;", "use rusqlite::Connection;",
                       'include!("../../native.rs");', "unsafe fn replay() {}"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_phase9_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase9 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P9 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P9 native changes"):
            native.compare(before, after, records, self.root, self.root)
    def test_baseline_accepts_exact_latest_patch_without_relaxing_checkpoint_or_shared_source(self):
        import json

        name = "telegram-integration/patches/reviewed.patch"
        path = self.root / name
        path.parent.mkdir(parents=True)
        path.write_bytes(b"immutable baseline patch\n")
        original = boundary.working_state(path)
        self.git("add", name)
        self.git("update-index", "--add", "--cacheinfo", "160000", boundary.NATIVE_PIN, "telegram-ios")
        self.git("commit", "-qm", "baseline patch and native pin")
        checkpoint = self.git("rev-parse", "HEAD").strip()
        checkpoint_tree = self.git("rev-parse", "HEAD^{tree}").strip()
        baseline = {
            "schemaVersion": 1,
            "checkpoint": {"commit": checkpoint, "tree": checkpoint_tree},
            "allowedNewPrefixes": list(boundary.BASELINE_ALLOWED_PREFIXES),
            "allowedNewFiles": list(boundary.BASELINE_ALLOWED_FILES),
            "native": {"gitlinkPath": "telegram-ios", "upstreamCommit": boundary.NATIVE_PIN,
                       "patches": {name: original["sha256"]},
                       "sourceManifest": {"files": {"app/source.swift": boundary.sha256(self.root / "app/source.swift")}}},
            "historicalBuildEvidence": {"receiptSHA256": {}},
        }
        baseline_path = self.root / "nexus-migration/baseline.json"
        baseline_path.parent.mkdir()
        baseline_path.write_text(json.dumps(baseline))
        self.phase4["reviewedFiles"] = {name: {"origin": original, "approved": [original]}}
        path.write_bytes(b"exact latest phase patch\n")
        latest = boundary.working_state(path)
        self.phase10["reviewedFiles"] = {name: {"origin": original, "approved": [original, latest]}}
        with patch.multiple(boundary, CHECKPOINT=checkpoint, CHECKPOINT_TREE=checkpoint_tree,
                            BASELINE_SHA256=boundary.sha256(baseline_path), REVIEWED_DOCUMENTS=[]), \
                patch.object(boundary, "phase3_approval", return_value={"reviewedDocuments": {}}):
            self.assertEqual(boundary.check_baseline(self.root), baseline)
            latest_records = self.phase10["reviewedFiles"]
            self.phase10["reviewedFiles"] = {}
            with self.assertRaisesRegex(ValueError, "Unreviewed current source/patch"):
                boundary.check_baseline(self.root)
            self.phase10["reviewedFiles"] = latest_records
            path.chmod(0o755)
            with self.assertRaisesRegex(ValueError, "Unreviewed current source/patch"):
                boundary.check_baseline(self.root)
            path.chmod(0o644)
            path.write_bytes(b"unreviewed patch bytes\n")
            with self.assertRaisesRegex(ValueError, "Unreviewed current source/patch"):
                boundary.check_baseline(self.root)
            path.write_bytes(b"exact latest phase patch\n")
            (self.root / "app/source.swift").write_text("unreviewed shared source")
            with self.assertRaisesRegex(ValueError, "Protected source/patch SHA256 differs"):
                boundary.check_baseline(self.root)
            baseline_path.write_text("{}")
            with self.assertRaisesRegex(ValueError, "Immutable pre-migration baseline changed"):
                boundary.check_baseline(self.root)

    def test_phase10_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase10_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase10_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/ChatController.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]["approved"].append(None)
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]
                record["approved"].append({"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64})
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase10_approval(altered)

    def test_phase10_overlay_freezes_p9_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p9_bytes = b"let exported = true\n"
        p9_state = {"mode": "100644", "sha256": hashlib.sha256(p9_bytes).hexdigest()}
        p10_bytes = b"let journaled = true\n"
        p10_state = {"mode": "100644", "sha256": hashlib.sha256(p10_bytes).hexdigest()}
        self.phase9.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p9_state]}})
        path.write_bytes(p9_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P9 export fixture")
        self.phase10.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p9_state, "approved": [p9_state, p10_state]}})
        self.check()
        path.write_bytes(p10_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P10 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P10 path state"):
            self.check()
        path.write_bytes(p10_bytes)
        self.phase10["reviewedFiles"][name]["origin"] = p10_state
        with self.assertRaisesRegex(ValueError, "P10 origin differs"):
            self.check()
        self.phase10["reviewedFiles"][name]["origin"] = p9_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase10_new_reviewed_path_cannot_authorize_neighbour_or_mode_change(self):
        name = "app/journal.swift"
        body = b"let ownJournal = true\n"
        state = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase10.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": None, "approved": [None, state]}})
        path = self.root / name
        path.write_bytes(body)
        self.check()
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed P10 path state"):
            self.check()
        path.chmod(0o644)
        (self.root / "app/neighbour.swift").write_bytes(body)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase10_does_not_relax_existing_ffi_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/native_history.rs"
        path.write_text("pub fn replay() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase10["ffiSourceModules"] = ["src/native_history.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("use std::fs;", "use std::net;", "use std::thread;", "use rusqlite::Connection;",
                       'include!("../../native.rs");', "unsafe fn replay() {}"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_phase10_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase10 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P10 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P10 native changes"):
            native.compare(before, after, records, self.root, self.root)

    def test_phase11_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase11_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase11_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/ChatController.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]["approved"].append(None)
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]
                record["approved"].append({"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64})
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase11_approval(altered)

    def test_phase11_overlay_freezes_p10_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p10_bytes = b"let exported = true\n"
        p10_state = {"mode": "100644", "sha256": hashlib.sha256(p10_bytes).hexdigest()}
        p11_bytes = b"let journaled = true\n"
        p11_state = {"mode": "100644", "sha256": hashlib.sha256(p11_bytes).hexdigest()}
        self.phase10.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p10_state]}})
        path.write_bytes(p10_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P10 export fixture")
        self.phase11.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p10_state, "approved": [p10_state, p11_state]}})
        self.check()
        path.write_bytes(p11_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P11 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P11 path state"):
            self.check()
        path.write_bytes(p11_bytes)
        self.phase11["reviewedFiles"][name]["origin"] = p11_state
        with self.assertRaisesRegex(ValueError, "P11 origin differs"):
            self.check()
        self.phase11["reviewedFiles"][name]["origin"] = p10_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase11_new_reviewed_path_cannot_authorize_neighbour_or_mode_change(self):
        name = "app/journal.swift"
        body = b"let ownJournal = true\n"
        state = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase11.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": None, "approved": [None, state]}})
        path = self.root / name
        path.write_bytes(body)
        self.check()
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed P11 path state"):
            self.check()
        path.chmod(0o644)
        (self.root / "app/neighbour.swift").write_bytes(body)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase11_does_not_relax_existing_ffi_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/native_outbox.rs"
        path.write_text("pub fn replay() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase11["ffiSourceModules"] = ["src/native_outbox.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("use std::fs;", "use std::net;", "use std::thread;", "use rusqlite::Connection;",
                       'include!("../../native.rs");', "unsafe fn replay() {}"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_phase11_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase11 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P11 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P11 content"):
            native.compare(before, before, records, self.root, self.root)
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P11 native changes"):
            native.compare(before, after, records, self.root, self.root)


    def test_phase12_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase12_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase12_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/ChatController.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]["approved"].append(None)
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]
                record["approved"].append({"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64})
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase12_approval(altered)

    def test_phase12_overlay_freezes_p11_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p11_bytes = b"let exported = true\n"
        p11_state = {"mode": "100644", "sha256": hashlib.sha256(p11_bytes).hexdigest()}
        p12_bytes = b"let journaled = true\n"
        p12_state = {"mode": "100644", "sha256": hashlib.sha256(p12_bytes).hexdigest()}
        self.phase11.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p11_state]}})
        path.write_bytes(p11_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P11 export fixture")
        self.phase12.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p11_state, "approved": [p11_state, p12_state]}})
        self.check()
        path.write_bytes(p12_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P12 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P12 path state"):
            self.check()
        path.write_bytes(p12_bytes)
        self.phase12["reviewedFiles"][name]["origin"] = p12_state
        with self.assertRaisesRegex(ValueError, "P12 origin differs"):
            self.check()
        self.phase12["reviewedFiles"][name]["origin"] = p11_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase12_new_reviewed_path_cannot_authorize_neighbour_or_mode_change(self):
        name = "app/journal.swift"
        body = b"let ownJournal = true\n"
        state = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase12.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": None, "approved": [None, state]}})
        path = self.root / name
        path.write_bytes(body)
        self.check()
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed P12 path state"):
            self.check()
        path.chmod(0o644)
        (self.root / "app/neighbour.swift").write_bytes(body)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase12_does_not_relax_existing_ffi_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/unapproved_dispatch.rs"
        path.write_text("pub fn replay() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase12["ffiSourceModules"] = ["src/unapproved_dispatch.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("use std::fs;", "use std::net;", "use std::thread;", "use rusqlite::Connection;",
                       'include!("../../native.rs");', "unsafe fn replay() {}"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_phase12_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase12 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P12 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P12 content"):
            native.compare(before, before, records, self.root, self.root)
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P12 native changes"):
            native.compare(before, after, records, self.root, self.root)


    def test_phase13_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase13_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase13_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/UnreviewedNeighbor.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]["approved"].append(None)
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]
                record["approved"].append({"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64})
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase13_approval(altered)

    def test_phase13_overlay_freezes_p12_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p12_bytes = b"let exported = true\n"
        p12_state = {"mode": "100644", "sha256": hashlib.sha256(p12_bytes).hexdigest()}
        p13_bytes = b"let journaled = true\n"
        p13_state = {"mode": "100644", "sha256": hashlib.sha256(p13_bytes).hexdigest()}
        self.phase12.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p12_state]}})
        path.write_bytes(p12_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P12 export fixture")
        self.phase13.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p12_state, "approved": [p12_state, p13_state]}})
        self.check()
        path.write_bytes(p13_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P13 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P13 path state"):
            self.check()
        path.write_bytes(p13_bytes)
        self.phase13["reviewedFiles"][name]["origin"] = p13_state
        with self.assertRaisesRegex(ValueError, "P13 origin differs"):
            self.check()
        self.phase13["reviewedFiles"][name]["origin"] = p12_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase13_new_reviewed_path_cannot_authorize_neighbour_or_mode_change(self):
        name = "app/journal.swift"
        body = b"let ownJournal = true\n"
        state = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase13.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": None, "approved": [None, state]}})
        path = self.root / name
        path.write_bytes(body)
        self.check()
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed P13 path state"):
            self.check()
        path.chmod(0o644)
        (self.root / "app/neighbour.swift").write_bytes(body)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase13_does_not_relax_existing_ffi_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/unapproved_producer.rs"
        path.write_text("pub fn replay() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase13["ffiSourceModules"] = ["src/unapproved_producer.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("use std::fs;", "use std::net;", "use std::thread;", "use rusqlite::Connection;",
                       'include!("../../native.rs");', "unsafe fn replay() {}"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_phase13_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase13 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P13 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P13 content"):
            native.compare(before, before, records, self.root, self.root)
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P13 native changes"):
            native.compare(before, after, records, self.root, self.root)


    def test_phase14_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase14_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase14_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/UnreviewedNeighbor.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]["approved"].append(None)
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["submodules/Postbox/Sources/Postbox.swift"]
                record["approved"].append({"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64})
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase14_approval(altered)

    def test_phase14_overlay_freezes_p13_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p13_bytes = b"let exported = true\n"
        p13_state = {"mode": "100644", "sha256": hashlib.sha256(p13_bytes).hexdigest()}
        p14_bytes = b"let journaled = true\n"
        p14_state = {"mode": "100644", "sha256": hashlib.sha256(p14_bytes).hexdigest()}
        self.phase13.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p13_state]}})
        path.write_bytes(p13_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P13 export fixture")
        self.phase14.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p13_state, "approved": [p13_state, p14_state]}})
        self.check()
        path.write_bytes(p14_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P14 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P14 path state"):
            self.check()
        path.write_bytes(p14_bytes)
        self.phase14["reviewedFiles"][name]["origin"] = p14_state
        with self.assertRaisesRegex(ValueError, "P14 origin differs"):
            self.check()
        self.phase14["reviewedFiles"][name]["origin"] = p13_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase14_new_reviewed_path_cannot_authorize_neighbour_or_mode_change(self):
        name = "app/journal.swift"
        body = b"let ownJournal = true\n"
        state = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase14.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": None, "approved": [None, state]}})
        path = self.root / name
        path.write_bytes(body)
        self.check()
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed P14 path state"):
            self.check()
        path.chmod(0o644)
        (self.root / "app/neighbour.swift").write_bytes(body)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase14_does_not_relax_existing_ffi_effect_barrier(self):
        ffi, approval = self.ffi_fixture()
        path = ffi / "src/unapproved_producer.rs"
        path.write_text("pub fn replay() {}")
        with self.assertRaisesRegex(ValueError, "Unreviewed FFI source module"):
            boundary.check_ffi_sources(ffi, approval)
        self.phase14["ffiSourceModules"] = ["src/unapproved_producer.rs"]
        boundary.check_ffi_sources(ffi, approval)
        for source in ("use std::fs;", "use std::net;", "use std::thread;", "use rusqlite::Connection;",
                       'include!("../../native.rs");', "unsafe fn replay() {}"):
            path.write_text(source)
            with self.subTest(source=source), self.assertRaises(ValueError):
                boundary.check_ffi_sources(ffi, approval)

    def test_phase14_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase14 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P14 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P14 content"):
            native.compare(before, before, records, self.root, self.root)
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P14 native changes"):
            native.compare(before, after, records, self.root, self.root)


    def test_phase16_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase16_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase16_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/UnreviewedNeighbor.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["submodules/CallListUI/Sources/CallListControllerNode.swift"]["approved"][-1] = None
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["submodules/CallListUI/Sources/CallListControllerNode.swift"]
                record["approved"][-1] = {"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64}
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase16_approval(altered)

    def test_phase16_overlay_freezes_p13_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p13_bytes = b"let exported = true\n"
        p13_state = {"mode": "100644", "sha256": hashlib.sha256(p13_bytes).hexdigest()}
        p14_bytes = b"let journaled = true\n"
        p14_state = {"mode": "100644", "sha256": hashlib.sha256(p14_bytes).hexdigest()}
        self.phase15.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p13_state]}})
        path.write_bytes(p13_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P15 export fixture")
        self.phase16.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p13_state, "approved": [p13_state, p14_state]}})
        self.check()
        path.write_bytes(p14_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P16 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P16 path state"):
            self.check()
        path.write_bytes(p14_bytes)
        self.phase16["reviewedFiles"][name]["origin"] = p14_state
        with self.assertRaisesRegex(ValueError, "P16 origin differs"):
            self.check()
        self.phase16["reviewedFiles"][name]["origin"] = p13_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase16_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase16 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P16 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P16 content"):
            native.compare(before, before, records, self.root, self.root)
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P16 native changes"):
            native.compare(before, after, records, self.root, self.root)

    def test_phase16_rejects_bad_staged_bytes_even_with_exact_working_copy(self):
        name = "app/source.swift"
        path = self.root / name
        original = boundary.working_state(path)
        body = b"let protocolInjected = true\n"
        final = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase16.update(parentCommit=self.checkpoint,
                            parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                            reviewedFiles={name: {"origin": original, "approved": [original, final]}})
        path.write_bytes(b"unreviewed staged bytes\n")
        self.git("add", name)
        path.write_bytes(body)
        with self.assertRaisesRegex(ValueError, "Unreviewed P16 path state"):
            self.check()
        self.git("add", name)
        self.check()
        path.unlink()
        with self.assertRaisesRegex(ValueError, "Unreviewed P16 path state"):
            self.check()

    def test_phase15_approval_rejects_scope_expansion_dependencies_and_deletions(self):
        approved = self.real_phase15_approval()
        changes = [("previousApprovalSHA256", "0" * 64), ("dependencyApprovalSHA256", "0" * 64),
                   ("parentCommit", None), ("parentTree", "0" * 40),
                   ("runtimeAuthority", "rust-authoritative"), ("serverActivation", True),
                   ("ffiSourceModules", ["src/everything.rs"]), ("nativeReviewedFiles", {}),
                   ("reviewedFiles", {}), ("scope", ""), ("extra", True)]
        for key, value in changes:
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase15_approval({**approved, key: value})
        for change in ("neighbour", "delete", "wildcard", "symlink", "wrong_mode"):
            altered = copy.deepcopy(approved)
            if change == "neighbour":
                altered["nativeReviewedFiles"]["submodules/TelegramUI/Sources/UnreviewedNeighbor.swift"] = {"origin": None, "approved": [None]}
            elif change == "delete":
                altered["nativeReviewedFiles"]["NexusBridge/source-manifest.json"]["approved"].append(None)
            elif change == "wildcard":
                altered["reviewedFiles"]["telegram-integration/**"] = {"origin": None, "approved": [None]}
            else:
                record = altered["nativeReviewedFiles"]["NexusBridge/source-manifest.json"]
                record["approved"].append({"mode": "120000" if change == "symlink" else "160000", "sha256": "0" * 64})
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase15_approval(altered)

    def test_phase15_overlay_freezes_p13_even_when_previous_state_was_reviewed(self):
        name = "app/source.swift"
        path = self.root / name
        first = path.read_bytes()
        first_state = boundary.working_state(path)
        p13_bytes = b"let exported = true\n"
        p13_state = {"mode": "100644", "sha256": hashlib.sha256(p13_bytes).hexdigest()}
        p14_bytes = b"let journaled = true\n"
        p14_state = {"mode": "100644", "sha256": hashlib.sha256(p14_bytes).hexdigest()}
        self.phase14.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": first_state, "approved": [first_state, p13_state]}})
        path.write_bytes(p13_bytes)
        self.git("add", name)
        self.git("commit", "-qm", "P14 export fixture")
        self.phase15.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                           parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": p13_state, "approved": [p13_state, p14_state]}})
        self.check()
        path.write_bytes(p14_bytes)
        self.check()
        self.git("add", name)
        self.check()
        self.git("commit", "-qm", "P15 journal fixture")
        self.check()
        path.write_bytes(first)
        with self.assertRaisesRegex(ValueError, "Unreviewed P15 path state"):
            self.check()
        path.write_bytes(p14_bytes)
        self.phase15["reviewedFiles"][name]["origin"] = p14_state
        with self.assertRaisesRegex(ValueError, "P15 origin differs"):
            self.check()
        self.phase15["reviewedFiles"][name]["origin"] = p13_state
        (self.root / "LICENSE").write_text("unapproved deletion of attribution")
        with self.assertRaises(ValueError):
            self.check()

    def test_phase15_new_reviewed_path_cannot_authorize_neighbour_or_mode_change(self):
        name = "app/journal.swift"
        body = b"let ownJournal = true\n"
        state = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase15.update(parentCommit=self.checkpoint, parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                           reviewedFiles={name: {"origin": None, "approved": [None, state]}})
        path = self.root / name
        path.write_bytes(body)
        self.check()
        path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Unreviewed P15 path state"):
            self.check()
        path.chmod(0o644)
        (self.root / "app/neighbour.swift").write_bytes(body)
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()

    def test_phase15_native_replay_rejects_unreviewed_bytes_and_neighbours(self):
        import check_native_phase15 as native
        before = boundary.tree(self.root, "HEAD")
        path = self.root / "app/source.swift"
        origin = boundary.working_state(path)
        path.write_text("let nativeJournal = true\n")
        approved = boundary.working_state(path)
        self.git("add", "app/source.swift")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        records = {"app/source.swift": {"origin": origin, "approved": [origin, approved]}}
        self.assertEqual(native.compare(before, after, records, self.root, self.root), ["app/source.swift"])
        records["app/source.swift"]["approved"] = [origin]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P15 content"):
            native.compare(before, after, records, self.root, self.root)
        records["app/source.swift"]["approved"] = [origin, approved]
        with self.assertRaisesRegex(ValueError, "Unreviewed native P15 content"):
            native.compare(before, before, records, self.root, self.root)
        (self.root / "LICENSE").write_text("unexpected neighbour\n")
        self.git("add", "LICENSE")
        after = boundary.tree(self.root, self.git("write-tree").strip())
        with self.assertRaisesRegex(ValueError, "Unreviewed P15 native changes"):
            native.compare(before, after, records, self.root, self.root)


    def test_phase15_exact_auth_origins_modes_and_new_file_set(self):
        approved = self.real_phase15_approval()
        name = "nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift"
        for change in ("missing_origin", "executable", "unchanged", "new_origin", "deletion"):
            altered = copy.deepcopy(approved)
            record = altered["reviewedFiles"][name]
            if change == "missing_origin":
                record["origin"] = None
                record["approved"][0] = None
            elif change == "executable":
                record["approved"][-1]["mode"] = "100755"
            elif change == "unchanged":
                record["approved"][-1] = copy.deepcopy(record["origin"])
            elif change == "new_origin":
                added = altered["reviewedFiles"][next(iter(boundary.PHASE15_NEW_FILES))]
                added["origin"] = added["approved"][-1]
                added["approved"][0] = added["origin"]
            else:
                record["approved"][-1] = None
            with self.subTest(change=change), self.assertRaises(ValueError):
                boundary.validate_phase15_approval(altered)

    def test_phase15_rejects_bad_staged_bytes_even_with_exact_working_copy(self):
        name = "app/source.swift"
        path = self.root / name
        original = boundary.working_state(path)
        body = b"let protocolInjected = true\n"
        final = {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}
        self.phase15.update(parentCommit=self.checkpoint,
                            parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                            reviewedFiles={name: {"origin": original, "approved": [original, final]}})
        path.write_bytes(b"unreviewed staged bytes\n")
        self.git("add", name)
        path.write_bytes(body)
        with self.assertRaisesRegex(ValueError, "Unreviewed P15 path state"):
            self.check()
        self.git("add", name)
        self.check()
        path.unlink()
        with self.assertRaisesRegex(ValueError, "Unreviewed P15 path state"):
            self.check()

    def test_phase15_baseline_auth_branch_is_exact_and_preserves_parent_and_neighbours(self):
        import json
        names = sorted(boundary.PHASE15_BASELINE_FILES)
        originals = {}
        for name in names:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(("original " + name + "\n").encode())
            originals[name] = boundary.working_state(path)
        self.git("add", ".")
        self.git("update-index", "--add", "--cacheinfo", "160000", boundary.NATIVE_PIN, "telegram-ios")
        self.git("commit", "-qm", "immutable Auth baseline")
        checkpoint = self.git("rev-parse", "HEAD").strip()
        checkpoint_tree = self.git("rev-parse", "HEAD^{tree}").strip()
        baseline = {
            "schemaVersion": 1,
            "checkpoint": {"commit": checkpoint, "tree": checkpoint_tree},
            "allowedNewPrefixes": list(boundary.BASELINE_ALLOWED_PREFIXES),
            "allowedNewFiles": list(boundary.BASELINE_ALLOWED_FILES),
            "native": {"gitlinkPath": "telegram-ios", "upstreamCommit": boundary.NATIVE_PIN,
                       "patches": {}, "sourceManifest": {"files": {
                           **{name: original["sha256"] for name, original in originals.items()},
                           "app/source.swift": boundary.sha256(self.root / "app/source.swift")}}},
            "historicalBuildEvidence": {"receiptSHA256": {}},
        }
        baseline_path = self.root / "nexus-migration/baseline.json"
        baseline_path.parent.mkdir()
        baseline_path.write_text(json.dumps(baseline))
        records = {}
        for name in names:
            path = self.root / name
            path.write_bytes(("reviewed injection " + name + "\n").encode())
            records[name] = {"origin": originals[name], "approved": [originals[name], boundary.working_state(path)]}
        self.phase15.update(parentCommit=checkpoint, parentTree=checkpoint_tree, reviewedFiles=records)
        with patch.multiple(boundary, CHECKPOINT=checkpoint, CHECKPOINT_TREE=checkpoint_tree,
                            BASELINE_SHA256=boundary.sha256(baseline_path), REVIEWED_DOCUMENTS=[]), \
                patch.object(boundary, "phase3_approval", return_value={"reviewedDocuments": {}}):
            self.assertEqual(boundary.check_baseline(self.root), baseline)
            for name in names:
                path = self.root / name
                accepted = path.read_bytes()
                for mutation in ("bytes", "mode", "missing", "symlink"):
                    if mutation == "bytes":
                        path.write_bytes(b"unreviewed Auth implementation\n")
                    elif mutation == "mode":
                        path.chmod(0o755)
                    elif mutation == "missing":
                        path.unlink()
                    else:
                        path.unlink()
                        path.symlink_to(self.root / "app/source.swift")
                    with self.subTest(name=name, mutation=mutation), self.assertRaisesRegex(ValueError, "Unreviewed P15 baseline Auth"):
                        boundary.check_baseline(self.root)
                    if path.is_symlink():
                        path.unlink()
                    path.write_bytes(accepted)
                    path.chmod(0o644)
                record = records[name]
                record["origin"] = record["approved"][-1]
                with self.assertRaisesRegex(ValueError, "immutable source"):
                    boundary.check_baseline(self.root)
                record["origin"] = originals[name]
            self.phase15["parentCommit"] = self.checkpoint
            with self.assertRaisesRegex(ValueError, "parent origin differs"):
                boundary.check_baseline(self.root)
            self.phase15["parentCommit"] = checkpoint
            neighbour = self.root / "app/source.swift"
            original = boundary.working_state(neighbour)
            neighbour.write_bytes(b"adjacent source must stay frozen\n")
            records["app/source.swift"] = {"origin": original, "approved": [original, boundary.working_state(neighbour)]}
            # Even a synthetic neighbouring approval cannot expand the literal
            # two-file baseline exception into a shared-source wildcard.
            with self.assertRaisesRegex(ValueError, "Protected source/patch SHA256 differs"):
                boundary.check_baseline(self.root)


if __name__ == "__main__":
    unittest.main()
