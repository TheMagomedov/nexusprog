//! Synthetic compatibility fixtures and file-boundary tests for the live Feed.
use nexus_core::feed::document::{Context, DocumentState};
use nexus_core::storage::document::DocumentRepository;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

static NEXT: AtomicU64 = AtomicU64::new(0);
const PHOTO: &str = "A1D224EE-72EE-4693-B57F-D2BB9ED97696.jpg";
const AUDIO: &str = "A1D224EE-72EE-4693-B57F-D2BB9ED97697.m4a";
const ORPHAN: &str = "unreferenced-rollback.bin";

struct Sandbox(PathBuf);
impl Sandbox {
    fn new() -> Self {
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let path = std::env::temp_dir().join(format!(
            "nexus-document-test-{}-{stamp}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&path).unwrap();
        Self(path)
    }
    fn source(&self) -> PathBuf {
        self.0.join("legacy")
    }
    fn database(&self) -> PathBuf {
        self.0.join("rust/feed.sqlite")
    }
    fn fixture(&self) -> Vec<u8> {
        let fixture = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap())
            .join("../nexus-migration/legacy-feed/fixtures/swift-codable-v1");
        fs::create_dir_all(self.source().join("media")).unwrap();
        for name in [PHOTO, AUDIO] {
            fs::copy(
                fixture.join("media").join(name),
                self.source().join("media").join(name),
            )
            .unwrap();
        }
        fs::write(
            self.source().join("media").join(ORPHAN),
            b"original orphan survives all writes",
        )
        .unwrap();
        let bytes = fs::read(fixture.join("feed-v1.json")).unwrap();
        fs::write(self.source().join("feed-v1.json"), &bytes).unwrap();
        bytes
    }
    fn open(&self) -> Result<DocumentRepository, nexus_core::storage::document::Error> {
        DocumentRepository::open(self.database(), Some(&self.source()), context(), None)
    }
}
impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
fn context() -> Context {
    Context {
        account_id: "synthetic-учётная-запись".into(),
        user_id: "synthetic-owner".into(),
        display_name: "Synthetic owner".into(),
        roles: vec![],
    }
}
fn empty_seed() -> Vec<u8> {
    DocumentState::empty(context(), "0A098EFD-714E-443D-BEEF-E165B0B246EA", vec![])
        .unwrap()
        .legacy_json()
        .unwrap()
}
fn document(repo: &DocumentRepository) -> Value {
    serde_json::from_slice(&repo.document_bytes().unwrap()).unwrap()
}
fn file_tree(root: &Path) -> BTreeMap<PathBuf, Vec<u8>> {
    fn scan(root: &Path, path: &Path, values: &mut BTreeMap<PathBuf, Vec<u8>>) {
        for entry in fs::read_dir(path).unwrap() {
            let path = entry.unwrap().path();
            if path.is_dir() {
                scan(root, &path, values);
            } else {
                values.insert(
                    path.strip_prefix(root).unwrap().to_path_buf(),
                    fs::read(path).unwrap(),
                );
            }
        }
    }
    let mut values = BTreeMap::new();
    scan(root, root, &mut values);
    values
}

#[test]
fn swift_fixture_import_is_lossless_and_keeps_original_and_orphan_bytes() {
    let s = Sandbox::new();
    let bytes = s.fixture();
    let original = file_tree(&s.source());
    let repo = s.open().unwrap();
    assert_eq!(
        document(&repo),
        serde_json::from_slice::<Value>(&bytes).unwrap()
    );
    assert_eq!(repo.revision(), 0);
    assert_eq!(file_tree(&s.source()), original);
    assert_eq!(
        fs::read(s.0.join("rust/origin/feed-v1.json")).unwrap(),
        bytes
    );
    for name in [PHOTO, AUDIO, ORPHAN] {
        assert_eq!(
            fs::read(s.0.join("rust/media").join(name)).unwrap(),
            original[&PathBuf::from("media").join(name)]
        );
        assert_eq!(
            fs::read(s.0.join("rust/origin/media").join(name)).unwrap(),
            original[&PathBuf::from("media").join(name)]
        );
    }
}

#[test]
fn current_writes_reopen_and_export_without_changing_the_original() {
    let s = Sandbox::new();
    s.fixture();
    let original = file_tree(&s.source());
    let mut repo = s.open().unwrap();
    repo.execute(
        json!({"op":"perform","action":{"kind":"set_like","postID":"post-1","value":false}}),
    )
    .unwrap();
    let changed = repo.document_bytes().unwrap();
    assert!(repo.revision() > 0);
    drop(repo);
    let reopened = s.open().unwrap();
    assert_eq!(reopened.document_bytes().unwrap(), changed);
    let exported = s.0.join("rollback");
    reopened.export(&exported).unwrap();
    assert_eq!(fs::read(exported.join("feed-v1.json")).unwrap(), changed);
    for name in [PHOTO, AUDIO, ORPHAN] {
        assert_eq!(
            fs::read(exported.join("media").join(name)).unwrap(),
            original[&PathBuf::from("media").join(name)]
        );
    }
    assert!(exported.join("rollback.json").is_file());
    assert!(reopened.export(&exported).is_err());
    assert_eq!(file_tree(&s.source()), original);
    // The rollback receipt is not a legacy app input. Copy the payload only.
    let restored = s.0.join("restored");
    fs::create_dir(&restored).unwrap();
    fs::copy(exported.join("feed-v1.json"), restored.join("feed-v1.json")).unwrap();
    fs::create_dir(restored.join("media")).unwrap();
    for name in [PHOTO, AUDIO, ORPHAN] {
        fs::copy(
            exported.join("media").join(name),
            restored.join("media").join(name),
        )
        .unwrap();
    }
    let imported = DocumentRepository::open(
        s.0.join("restored-rust/feed.sqlite"),
        Some(&restored),
        context(),
        None,
    )
    .unwrap();
    assert_eq!(imported.document_bytes().unwrap(), changed);
}

#[test]
fn corrupt_future_duplicate_and_wrong_account_documents_are_not_seeded_over() {
    let fixture = Sandbox::new();
    let bytes = fixture.fixture();
    let text = String::from_utf8(bytes.clone()).unwrap();
    let mut future: Value = serde_json::from_slice(&bytes).unwrap();
    future["schema"] = json!(99);
    let mut foreign: Value = serde_json::from_slice(&bytes).unwrap();
    foreign["accountID"] = json!("other");
    for invalid in [
        b"{broken".to_vec(),
        serde_json::to_vec(&future).unwrap(),
        serde_json::to_vec(&foreign).unwrap(),
        text.replacen('{', "{\"schema\":1,", 1).into_bytes(),
    ] {
        let s = Sandbox::new();
        s.fixture();
        fs::write(s.source().join("feed-v1.json"), &invalid).unwrap();
        let before = file_tree(&s.source());
        assert!(
            DocumentRepository::open(
                s.database(),
                Some(&s.source()),
                context(),
                Some(&empty_seed())
            )
            .is_err()
        );
        assert_eq!(file_tree(&s.source()), before);
    }
}

#[test]
fn missing_source_with_existing_media_never_replaces_data_with_seed() {
    let s = Sandbox::new();
    s.fixture();
    fs::remove_file(s.source().join("feed-v1.json")).unwrap();
    let before = file_tree(&s.source());
    assert!(
        DocumentRepository::open(
            s.database(),
            Some(&s.source()),
            context(),
            Some(&empty_seed())
        )
        .is_err()
    );
    assert_eq!(file_tree(&s.source()), before);
}

#[test]
fn failed_import_can_retry_after_missing_media_is_restored() {
    let s = Sandbox::new();
    s.fixture();
    let path = s.source().join("media").join(PHOTO);
    let photo = fs::read(&path).unwrap();
    fs::remove_file(&path).unwrap();
    let before = file_tree(&s.source());
    assert!(s.open().is_err());
    assert_eq!(file_tree(&s.source()), before);
    fs::write(&path, &photo).unwrap();
    let restored = file_tree(&s.source());
    let repo = s.open().unwrap();
    assert_eq!(document(&repo)["posts"].as_array().unwrap().len(), 1);
    assert_eq!(file_tree(&s.source()), restored);
}

#[test]
fn exclusive_owner_and_account_identity_are_enforced() {
    let s = Sandbox::new();
    s.fixture();
    let first = s.open().unwrap();
    assert!(s.open().is_err());
    drop(first);
    let mut other = context();
    other.account_id = "different".into();
    assert!(DocumentRepository::open(s.database(), Some(&s.source()), other, None).is_err());
    assert!(s.open().is_ok());
}

#[test]
fn missing_or_modified_owned_media_fails_closed_on_reopen_and_reload() {
    let s = Sandbox::new();
    s.fixture();
    let mut repo = s.open().unwrap();
    let path = s.0.join("rust/media").join(PHOTO);
    let bytes = fs::read(&path).unwrap();
    fs::write(&path, vec![0; bytes.len()]).unwrap();
    assert!(repo.reload().is_err());
    assert!(repo.requires_reload());
    assert!(repo.execute(json!({"op":"snapshot"})).is_err());
    drop(repo);
    assert!(s.open().is_err());
    fs::write(&path, &bytes).unwrap();
    let repo = s.open().unwrap();
    drop(repo);
    fs::remove_file(path).unwrap();
    assert!(s.open().is_err());
}

#[test]
fn absent_source_allows_seed_and_reopen_ignores_new_seed() {
    let s = Sandbox::new();
    let seed = empty_seed();
    let repo =
        DocumentRepository::open(s.database(), Some(&s.source()), context(), Some(&seed)).unwrap();
    let before = repo.document_bytes().unwrap();
    drop(repo);
    let reopened = DocumentRepository::open(
        s.database(),
        Some(&s.source()),
        context(),
        Some(b"invalid later seed"),
    )
    .unwrap();
    assert_eq!(reopened.document_bytes().unwrap(), before);
}

#[test]
fn interrupted_seed_import_resumes_only_identical_original_bytes() {
    let s = Sandbox::new();
    let seed = empty_seed();
    fs::create_dir_all(s.0.join("rust/origin")).unwrap();
    fs::create_dir(s.0.join("rust/media")).unwrap();
    fs::write(s.0.join("rust/origin/feed-v1.json"), &seed).unwrap();
    assert!(DocumentRepository::open(s.database(), None, context(), Some(b"different")).is_err());
    let repo = DocumentRepository::open(s.database(), None, context(), Some(&seed)).unwrap();
    assert_eq!(repo.document_bytes().unwrap(), seed);
}

#[test]
fn media_import_rejects_forgery_and_only_reclaims_new_unreferenced_bytes() {
    let s = Sandbox::new();
    s.fixture();
    let mut repo = s.open().unwrap();
    let bytes = b"new bounded media";
    let staged = s.0.join("staged-photo");
    fs::write(&staged, bytes).unwrap();
    let descriptor = json!({"id":"BE618E60-AB3D-4E4C-92C3-DB9FF054486C","kind":"photo","relativePath":"BE618E60-AB3D-4E4C-92C3-DB9FF054486C.jpg","width":1,"height":1,"byteCount":bytes.len()});
    let before = repo.document_bytes().unwrap();
    let mut forged = descriptor.clone();
    forged["relativePath"] = json!("../escape.jpg");
    assert!(repo.import_media(&staged, forged).is_err());
    let mut wrong = descriptor.clone();
    wrong["byteCount"] = json!(bytes.len() + 1);
    assert!(repo.import_media(&staged, wrong).is_err());
    assert_eq!(repo.document_bytes().unwrap(), before);
    repo.import_media(&staged, descriptor.clone()).unwrap();
    let owned = repo.media_path(&descriptor).unwrap();
    assert_eq!(fs::read(&owned).unwrap(), bytes);
    repo.discard_media(&descriptor).unwrap();
    assert!(repo.media_path(&descriptor).is_err());
    assert!(!owned.exists());
    drop(repo);
    let repo = s.open().unwrap();
    let exported = s.0.join("recovery");
    repo.export(&exported).unwrap();
    assert!(
        !exported
            .join("media")
            .join(descriptor["relativePath"].as_str().unwrap())
            .exists()
    );
    assert_eq!(
        fs::read(exported.join("media").join(ORPHAN)).unwrap(),
        b"original orphan survives all writes"
    );
}

#[cfg(unix)]
#[test]
fn source_symlinks_and_hardlinks_and_owned_directory_redirection_are_rejected() {
    use std::os::unix::fs::symlink;
    for hardlink in [false, true] {
        let s = Sandbox::new();
        s.fixture();
        let path = s.source().join("media").join(PHOTO);
        let outside = s.0.join("outside-photo");
        fs::rename(&path, &outside).unwrap();
        if hardlink {
            fs::hard_link(&outside, &path).unwrap();
        } else {
            symlink(&outside, &path).unwrap();
        }
        assert!(s.open().is_err());
        assert!(outside.is_file());
    }
    let s = Sandbox::new();
    s.fixture();
    let repo = s.open().unwrap();
    drop(repo);
    let owned = s.0.join("rust/media");
    let redirected = s.0.join("redirected");
    fs::rename(&owned, &redirected).unwrap();
    symlink(&redirected, &owned).unwrap();
    assert!(
        s.open().is_err(),
        "owned parent directory symlink must not pass file hashes"
    );
}

#[test]
fn opaque_numeric_extensions_survive_storage_mutation_reopen_and_rollback() {
    let s = Sandbox::new();
    let bytes = s.fixture();
    let mut text = String::from_utf8(bytes).unwrap();
    let end = text.rfind('}').unwrap();
    text.insert_str(
        end,
        &format!(
            ",\"future_numeric\":{},\"future_object\":{{\"enabled\":true}}",
            "9".repeat(400)
        ),
    );
    fs::write(s.source().join("feed-v1.json"), text.as_bytes()).unwrap();
    let mut repo = s.open().unwrap();
    repo.execute(
        json!({"op":"perform","action":{"kind":"set_like","postID":"post-1","value":false}}),
    )
    .unwrap();
    drop(repo);
    let reopened = s.open().unwrap();
    let durable = String::from_utf8(reopened.document_bytes().unwrap()).unwrap();
    assert!(durable.contains(&"9".repeat(400)));
    assert_eq!(document(&reopened)["future_object"]["enabled"], true);
    let rollback = s.0.join("rollback");
    reopened.export(&rollback).unwrap();
    assert_eq!(
        fs::read(rollback.join("feed-v1.json")).unwrap(),
        durable.as_bytes()
    );
    assert_eq!(
        fs::read(s.source().join("feed-v1.json")).unwrap(),
        text.as_bytes()
    );
}

#[test]
fn failed_sqlite_commit_never_publishes_candidate_and_media_waits_for_reconciliation() {
    let s = Sandbox::new();
    s.fixture();
    let mut repo = s.open().unwrap();
    let before = repo.document_bytes().unwrap();
    let revision = repo.revision();
    let external = rusqlite::Connection::open(s.database()).unwrap();
    external.execute_batch("CREATE TRIGGER reject_feed_write BEFORE UPDATE ON snapshots BEGIN SELECT RAISE(ABORT, 'synthetic failed commit'); END;").unwrap();
    assert!(
        repo.execute(
            json!({"op":"perform","action":{"kind":"set_like","postID":"post-1","value":false}})
        )
        .is_err()
    );
    assert!(repo.requires_reload());
    assert_eq!(repo.document_bytes().unwrap(), before);
    assert_eq!(repo.revision(), revision);
    assert!(repo.execute(json!({"op":"snapshot"})).is_err());
    external
        .execute_batch("DROP TRIGGER reject_feed_write;")
        .unwrap();
    repo.reload().unwrap();
    assert_eq!(repo.document_bytes().unwrap(), before);
    external.execute_batch("CREATE TRIGGER reject_feed_write BEFORE UPDATE ON snapshots BEGIN SELECT RAISE(ABORT, 'synthetic failed commit'); END;").unwrap();
    let staged = s.0.join("staged");
    fs::write(&staged, b"synthetic bytes").unwrap();
    let descriptor = json!({"id":"BE618E60-AB3D-4E4C-92C3-DB9FF054486D","kind":"photo","relativePath":"BE618E60-AB3D-4E4C-92C3-DB9FF054486D.jpg","width":1,"height":1,"byteCount":15});
    assert!(repo.import_media(&staged, descriptor.clone()).is_err());
    assert!(repo.requires_reload());
    let copied =
        s.0.join("rust/media")
            .join(descriptor["relativePath"].as_str().unwrap());
    assert!(
        copied.is_file(),
        "uncertain write must not destroy possibly committed media"
    );
    assert_eq!(repo.document_bytes().unwrap(), before);
    external
        .execute_batch("DROP TRIGGER reject_feed_write;")
        .unwrap();
    drop(external);
    repo.reload().unwrap();
    assert!(
        !copied.exists(),
        "confirmed old snapshot permits reclaiming the uncommitted UUID file"
    );
    assert_eq!(repo.document_bytes().unwrap(), before);
    assert_eq!(
        fs::read(s.0.join("rust/media").join(ORPHAN)).unwrap(),
        b"original orphan survives all writes"
    );
}

#[test]
fn seed_receipt_survives_restart_with_a_new_random_draft_id() {
    let s = Sandbox::new();
    let original = empty_seed();
    let mut new_seed: Value = serde_json::from_slice(&original).unwrap();
    new_seed["snapshot"]["draft"]["id"] = json!("1A098EFD-714E-443D-BEEF-E165B0B246EA");
    fs::create_dir_all(s.0.join("rust/origin")).unwrap();
    fs::create_dir(s.0.join("rust/media")).unwrap();
    // Crash after the durable seed marker but before the manifest/SQLite commit.
    fs::write(s.0.join("rust/origin/seed-v1.json"), &original).unwrap();
    let repo = DocumentRepository::open(
        s.database(),
        None,
        context(),
        Some(&serde_json::to_vec(&new_seed).unwrap()),
    )
    .unwrap();
    assert_eq!(repo.document_bytes().unwrap(), original);
    assert_eq!(
        fs::read(s.0.join("rust/origin/feed-v1.json")).unwrap(),
        original
    );
    assert_eq!(
        fs::read(s.0.join("rust/origin/seed-v1.json")).unwrap(),
        original
    );
    drop(repo);
    assert_eq!(
        DocumentRepository::open(s.database(), None, context(), None)
            .unwrap()
            .document_bytes()
            .unwrap(),
        original
    );
}

#[test]
fn recognized_interrupted_copy_is_reclaimed_but_unrecognized_files_and_originals_survive() {
    let s = Sandbox::new();
    s.fixture();
    let repo = s.open().unwrap();
    drop(repo);
    let media = s.0.join("rust/media");
    let partial = media.join(".BE618E60-AB3D-4E4C-92C3-DB9FF054486D.jpg.nexus-copy");
    let unknown = media.join("unrecognized-private-file.bin");
    fs::write(&partial, b"interrupted copy").unwrap();
    fs::write(&unknown, b"do not infer ownership").unwrap();
    let repo = s.open().unwrap();
    assert!(!partial.exists());
    assert_eq!(fs::read(unknown).unwrap(), b"do not infer ownership");
    assert_eq!(
        fs::read(s.0.join("rust/origin/media").join(ORPHAN)).unwrap(),
        b"original orphan survives all writes"
    );
    assert_eq!(document(&repo)["posts"].as_array().unwrap().len(), 1);
}

#[test]
fn removing_imported_catalog_media_frees_working_copy_but_keeps_original_in_recovery() {
    let s = Sandbox::new();
    let original = s.fixture();
    let before = file_tree(&s.source());
    let mut repo = s.open().unwrap();
    let descriptor = document(&repo)["media"][0].clone();
    let working = repo.media_path(&descriptor).unwrap();
    repo.execute(json!({"op":"perform","action":{"kind":"delete_own_post","postID":"post-1"},"now":812345679.25,"ids":{"auditID":"BE618E60-AB3D-4E4C-92C3-DB9FF054486D"}})).unwrap();
    repo.discard_media(&descriptor).unwrap();
    assert!(!working.exists());
    assert!(repo.media_path(&descriptor).is_err());
    drop(repo);
    let reopened = s.open().unwrap();
    let export = s.0.join("recovery");
    reopened.export(&export).unwrap();
    assert_eq!(
        fs::read(export.join("media").join(PHOTO)).unwrap(),
        before[&PathBuf::from("media").join(PHOTO)]
    );
    assert_eq!(
        fs::read(s.0.join("rust/origin/feed-v1.json")).unwrap(),
        original
    );
    assert_eq!(file_tree(&s.source()), before);
    assert!(
        document(&reopened)["media"]
            .as_array()
            .unwrap()
            .iter()
            .all(|m| m["id"] != descriptor["id"])
    );
}
