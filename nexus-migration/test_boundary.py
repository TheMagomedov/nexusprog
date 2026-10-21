"""Temporary-repository regression tests; never mutate the working repository."""
from pathlib import Path
import copy
import subprocess
import tempfile
import unittest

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
[lib]
crate-type = ["rlib", "staticlib"]
''')
        lock = Path(__file__).resolve().parents[1] / "nexus-core/Cargo.lock"
        (core / "Cargo.lock").write_bytes(lock.read_bytes())
        (core / "src/lib.rs").write_text("#![forbid(unsafe_code)]\npub fn identity(id: u64) -> u64 { id }\n")
        return core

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
                         ('["derive"]', '[]'), ('"=0.4.3"', '{ version = "=0.4.3", optional = true }')):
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
        self.assertEqual(len(approval["packages"]), 45)
        root = Path(__file__).resolve().parents[1]
        self.assertEqual(boundary.sha256(root / "nexus-migration/baseline.json"), boundary.BASELINE_SHA256)
        self.assertEqual(boundary.sha256(root / "nexus-core/Cargo.lock"), approval["lockSHA256"])
        self.assertTrue(all(p["source"] == boundary.REGISTRY for p in approval["packages"]))


if __name__ == "__main__":
    unittest.main()
