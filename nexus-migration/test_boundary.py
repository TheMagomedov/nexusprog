"""Temporary-repository regression tests; never mutate the working repository."""
from pathlib import Path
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
[lib]
crate-type = ["rlib", "staticlib"]
''')
        (core / "Cargo.lock").write_text('''version = 4
[[package]]
name = "nexus-core"
version = "0.1.0"
''')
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
        for table in ("dependencies", "dev-dependencies", "target.'cfg(unix)'.build-dependencies"):
            manifest.write_text(original + f'\n[{table}]\nlegacy = {{ path = "../old-core" }}\n')
            with self.subTest(table=table), self.assertRaisesRegex(ValueError, "dependencies"):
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


if __name__ == "__main__":
    unittest.main()
