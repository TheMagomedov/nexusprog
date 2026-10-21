//! Durable production Feed and non-destructive import of the local document.
//! Platform codecs inspect media; this boundary owns files, integrity receipts,
//! exclusive access, and publication only after a full SQLite commit.
use super::{SnapshotVersion, SqliteStore};
use crate::feed::{
    FeedError,
    document::{Context, DocumentState},
};
use crate::outbox::AccountId;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::fs::{self, File, Metadata, OpenOptions};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

const NAMESPACE: &str = "nexus.feed.document";
const MANIFEST: &str = "feed-v1.json";
const MAX_FILE: u64 = 64 * 1024 * 1024;

#[derive(Debug)]
pub enum Error {
    Storage(super::Error),
    Domain(FeedError),
    Io(std::io::Error),
    InvalidPath,
    InvalidSource(String),
    SourceChanged,
    MissingSource,
    MissingSnapshot,
    ReloadRequired,
    MediaMismatch,
    ReferencedMedia,
    DestinationExists,
}
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Feed storage: {self:?}")
    }
}
impl std::error::Error for Error {}
impl From<super::Error> for Error {
    fn from(e: super::Error) -> Self {
        Self::Storage(e)
    }
}
impl From<FeedError> for Error {
    fn from(e: FeedError) -> Self {
        Self::Domain(e)
    }
}
impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Self::Io(e)
    }
}
pub type Result<T> = std::result::Result<T, Error>;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
struct FileReceipt {
    size: u64,
    sha256: String,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Receipt {
    version: u32,
    account_id: String,
    origin: String,
    // Original bytes, including orphan files, never participate in garbage collection.
    original: BTreeMap<String, FileReceipt>,
    // Includes retained orphans. Logical deletion never destroys rollback evidence.
    media: BTreeMap<String, FileReceipt>,
}

pub struct DocumentRepository {
    store: SqliteStore,
    account: AccountId,
    state: DocumentState,
    version: SnapshotVersion,
    root: PathBuf,
    receipt: Receipt,
    reload_required: bool,
}

impl DocumentRepository {
    pub fn open(
        database_path: impl AsRef<Path>,
        legacy_directory: Option<&Path>,
        context: Context,
        seed: Option<&[u8]>,
    ) -> Result<Self> {
        let database_path = database_path.as_ref();
        let parent = database_path
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .ok_or(Error::InvalidPath)?;
        let root = private_directory(parent)?;
        let filename = database_path.file_name().ok_or(Error::InvalidPath)?;
        let mut store = SqliteStore::open(root.join(filename))?;
        let encoded: String = context
            .account_id
            .as_bytes()
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        let account = AccountId::new(encoded)
            .map_err(|_| Error::InvalidSource("invalid account identity".into()))?;
        if let Some(saved) = store.snapshot(&account, NAMESPACE, 1)? {
            let state = DocumentState::from_json(context, &saved.bytes)?;
            let receipt = decode_receipt(&saved.bytes, &state)?;
            verify_receipt(&root, &receipt)?;
            validate_catalog(&state, &receipt.media)?;
            reclaim_uncommitted(&root, &receipt);
            return Ok(Self {
                store,
                account,
                state,
                version: saved.version,
                root,
                receipt,
                reload_required: false,
            });
        }
        // A missing snapshot in a nonempty database directory is not permission
        // to discard import evidence or generate replacement content.
        let media_root = private_directory(&root.join("media"))?;
        let origin_root = private_directory(&root.join("origin"))?;
        let source = match legacy_directory {
            Some(path) => match fs::symlink_metadata(path) {
                Ok(meta) if meta.is_dir() && !meta.file_type().is_symlink() => {
                    Some(fs::canonicalize(path)?)
                }
                Ok(_) => return Err(Error::InvalidPath),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
                Err(e) => return Err(e.into()),
            },
            None => None,
        };
        if source
            .as_ref()
            .is_some_and(|p| root.starts_with(p) || p.starts_with(&root))
        {
            return Err(Error::InvalidPath);
        }
        let existing = source
            .as_ref()
            .map(|p| source_manifest(p))
            .transpose()?
            .flatten();
        let (bytes, origin) = match existing {
            Some(bytes) => (bytes, "legacy"),
            None => {
                // A crash during a seed import can leave an identical private
                // manifest. Resume that import, but never seed over media or
                // an unrecognized backup from another source.
                if fs::read_dir(&media_root)?.next().is_some() {
                    return Err(Error::MissingSource);
                }
                for entry in fs::read_dir(&origin_root)? {
                    let name = entry?.file_name();
                    if name != MANIFEST
                        && name != "seed-v1.json"
                        && name != "import.json"
                        && name != ".seed-v1.json.nexus-copy"
                        && name != ".feed-v1.json.nexus-copy"
                        && name != ".import.json.nexus-copy"
                    {
                        return Err(Error::MissingSource);
                    }
                }
                let seed_path = origin_root.join("seed-v1.json");
                let bytes = if fs::symlink_metadata(&seed_path).is_ok() {
                    read_bounded(&seed_path, MAX_FILE)?
                } else {
                    let supplied = seed.ok_or(Error::MissingSource)?.to_vec();
                    // Backward-compatible interrupted import only when the
                    // existing bytes are identical. A legacy import whose
                    // source disappeared is never reclassified as a new seed.
                    if fs::symlink_metadata(origin_root.join(MANIFEST)).is_ok()
                        && read_bounded(&origin_root.join(MANIFEST), MAX_FILE)? != supplied
                    {
                        return Err(Error::MissingSource);
                    }
                    DocumentState::import_legacy(context.clone(), &supplied)?;
                    write_identical(&seed_path, &supplied)?;
                    supplied
                };
                (bytes, "seed")
            }
        };
        let state = DocumentState::import_legacy(context.clone(), &bytes)?;
        let mut receipt = Receipt {
            version: 1,
            account_id: context.account_id,
            origin: origin.into(),
            original: BTreeMap::new(),
            media: BTreeMap::new(),
        };
        write_identical(&origin_root.join(MANIFEST), &bytes)?;
        receipt
            .original
            .insert(MANIFEST.into(), digest_bytes(&bytes));
        if origin == "seed" {
            receipt
                .original
                .insert("seed-v1.json".into(), digest_bytes(&bytes));
        }
        if origin == "legacy" {
            let source = source.as_ref().ok_or(Error::MissingSource)?;
            let source_media = plain_directory(&source.join("media"))?;
            let original_media = private_directory(&origin_root.join("media"))?;
            let names = list_files(&source_media)?;
            for name in &names {
                let info =
                    copy_verified(&source_media.join(name), &original_media.join(name), None)?;
                copy_verified(
                    &original_media.join(name),
                    &media_root.join(name),
                    Some(&info),
                )?;
                receipt
                    .original
                    .insert(format!("media/{name}"), info.clone());
                receipt.media.insert(name.clone(), info);
            }
            // Require a stable source at publication; an old writer cannot be
            // silently overtaken even if it updates only an orphan attachment.
            if list_files(&source_media)? != names
                || read_bounded(
                    &source.join(MANIFEST),
                    crate::limits::MAX_SNAPSHOT_BYTES as u64,
                )? != bytes
            {
                return Err(Error::SourceChanged);
            }
            for (name, expected) in &receipt.media {
                if hash_file(&source_media.join(name), MAX_FILE)? != *expected {
                    return Err(Error::SourceChanged);
                }
            }
        }
        validate_catalog(&state, &receipt.media)?;
        let receipt_bytes = serde_json::to_vec(&receipt).map_err(json_error)?;
        write_identical(&origin_root.join("import.json"), &receipt_bytes)?;
        sync_directory(&media_root)?;
        sync_directory(&origin_root)?;
        sync_directory(&root)?;
        let bytes = encode(&state, &receipt)?;
        let version = store.compare_and_swap_snapshot(&account, NAMESPACE, None, 1, &bytes)?;
        Ok(Self {
            store,
            account,
            state,
            version,
            root,
            receipt,
            reload_required: false,
        })
    }

    pub fn revision(&self) -> u64 {
        self.state.revision()
    }
    pub fn requires_reload(&self) -> bool {
        self.reload_required
    }
    pub fn document_bytes(&self) -> Result<Vec<u8>> {
        Ok(self.state.legacy_json()?)
    }

    pub fn reload(&mut self) -> Result<()> {
        self.reload_required = true;
        let saved = self
            .store
            .snapshot(&self.account, NAMESPACE, 1)?
            .ok_or(Error::MissingSnapshot)?;
        let state = DocumentState::from_json(self.state.context().clone(), &saved.bytes)?;
        let receipt = decode_receipt(&saved.bytes, &state)?;
        verify_receipt(&self.root, &receipt)?;
        validate_catalog(&state, &receipt.media)?;
        self.state = state;
        self.receipt = receipt;
        self.version = saved.version;
        self.reload_required = false;
        reclaim_uncommitted(&self.root, &self.receipt);
        Ok(())
    }

    pub fn execute(&mut self, command: Value) -> Result<Value> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        // Only the file-owning boundary may register/discard attachments.
        if matches!(
            command.get("op").and_then(Value::as_str),
            Some("register_media" | "discard_media")
        ) {
            return Err(Error::MediaMismatch);
        }
        let mut candidate = self.state.clone();
        let result = candidate.execute(command)?;
        if candidate.revision() != self.state.revision() {
            self.commit(candidate, self.receipt.clone())?;
        }
        Ok(result)
    }

    fn commit(&mut self, candidate: DocumentState, mut receipt: Receipt) -> Result<()> {
        owned_directories(&self.root, &receipt)?;
        validate_catalog(&candidate, &receipt.media)?;
        let live: std::collections::BTreeSet<String> = catalog(&candidate)?
            .iter()
            .map(media_name)
            .collect::<Result<_>>()?;
        let previous: std::collections::BTreeSet<String> = catalog(&self.state)?
            .iter()
            .map(media_name)
            .collect::<Result<_>>()?;
        receipt.media.retain(|name, _| {
            live.contains(name)
                || (receipt.original.contains_key(&format!("media/{name}"))
                    && !previous.contains(name))
        });
        let bytes = encode(&candidate, &receipt)?;
        // Revalidate serialization/account/schema before it can reach disk.
        DocumentState::from_json(self.state.context().clone(), &bytes)?;
        match self.store.compare_and_swap_snapshot(
            &self.account,
            NAMESPACE,
            Some(self.version),
            1,
            &bytes,
        ) {
            Ok(version) => {
                self.version = version;
                self.state = candidate;
                self.receipt = receipt;
                // Cleanup failure cannot turn a committed action into an error
                // that callers might retry. Reopen/import retries this cleanup.
                reclaim_uncommitted(&self.root, &self.receipt);
                Ok(())
            }
            Err(error) => {
                self.reload_required = true;
                Err(error.into())
            }
        }
    }

    pub fn import_media(&mut self, source: &Path, descriptor: Value) -> Result<Value> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        owned_directories(&self.root, &self.receipt)?;
        reclaim_uncommitted(&self.root, &self.receipt);
        let name = media_name(&descriptor)?;
        let size = descriptor
            .get("byteCount")
            .and_then(Value::as_u64)
            .ok_or(Error::MediaMismatch)?;
        if size == 0 || size > MAX_FILE {
            return Err(Error::MediaMismatch);
        }
        // All quotas and descriptor semantics are checked before filesystem writes.
        let mut candidate = self.state.clone();
        let result = candidate.execute(json!({"op":"register_media","media":descriptor}))?;
        let destination = self.root.join("media").join(&name);
        let info = hash_file(source, MAX_FILE)?;
        if info.size != size {
            return Err(Error::MediaMismatch);
        }
        if !self.receipt.media.contains_key(&name) {
            let tracked = catalog(&self.state)?
                .iter()
                .map(|m| {
                    m.get("byteCount")
                        .and_then(Value::as_u64)
                        .unwrap_or(MAX_FILE)
                })
                .sum::<u64>();
            let used = fs::read_dir(self.root.join("media"))?.try_fold(
                tracked,
                |used, entry| -> Result<u64> {
                    let entry = entry?;
                    if entry
                        .file_name()
                        .to_str()
                        .is_some_and(|n| self.receipt.media.contains_key(n))
                    {
                        return Ok(used);
                    }
                    used.checked_add(regular(&entry.path())?.len())
                        .ok_or(Error::MediaMismatch)
                },
            )?;
            if used.saturating_add(size) > 256 * 1024 * 1024 {
                return Err(Error::MediaMismatch);
            }
        }
        if self
            .receipt
            .original
            .get(&format!("media/{name}"))
            .is_some_and(|prior| *prior != info)
        {
            return Err(Error::MediaMismatch);
        }
        if self
            .receipt
            .media
            .get(&name)
            .is_some_and(|prior| *prior != info)
        {
            return Err(Error::MediaMismatch);
        }
        copy_verified(source, &destination, Some(&info))?;
        sync_directory(&self.root.join("media"))?;
        let mut receipt = self.receipt.clone();
        receipt.media.insert(name, info);
        // Retain an orphan on uncertain commit, so reload can never expose a
        // reference whose file was removed by error cleanup.
        self.commit(candidate, receipt)?;
        Ok(result)
    }

    pub fn media_path(&self, descriptor: &Value) -> Result<PathBuf> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        owned_directories(&self.root, &self.receipt)?;
        let name = media_name(descriptor)?;
        if !catalog(&self.state)?
            .iter()
            .any(|m| same_descriptor(m, descriptor))
        {
            return Err(Error::MediaMismatch);
        }
        let expected = self.receipt.media.get(&name).ok_or(Error::MediaMismatch)?;
        let path = self.root.join("media").join(name);
        if hash_file(&path, MAX_FILE)? != *expected {
            return Err(Error::MediaMismatch);
        }
        Ok(path)
    }

    pub fn discard_media(&mut self, descriptor: &Value) -> Result<()> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        let id = descriptor
            .get("id")
            .and_then(Value::as_str)
            .ok_or(Error::MediaMismatch)?;
        if !catalog(&self.state)?
            .iter()
            .any(|m| same_descriptor(m, descriptor))
        {
            return Ok(());
        }
        let mut candidate = self.state.clone();
        candidate.execute(json!({"op":"discard_media","mediaID":id}))?;
        if candidate.revision() != self.state.revision() {
            self.commit(candidate, self.receipt.clone())?;
        }
        // Original migration evidence is retained. New unused imports are
        // reclaimed only after their catalogue removal has committed.
        Ok(())
    }

    /// Publishes a separate rollback package with current writes and all media.
    /// Never replaces the source account directory. A failed export stays private
    /// at a predictable partial path and can be safely resumed with identical state.
    pub fn export(&self, destination: &Path) -> Result<()> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        owned_directories(&self.root, &self.receipt)?;
        if fs::symlink_metadata(destination).is_ok() {
            return Err(Error::DestinationExists);
        }
        let parent = plain_directory(destination.parent().ok_or(Error::InvalidPath)?)?;
        let name = destination
            .file_name()
            .and_then(|s| s.to_str())
            .ok_or(Error::InvalidPath)?;
        safe_name(name)?;
        let partial = parent.join(format!(".{name}.nexus-partial"));
        let target = parent.join(name);
        if partial.starts_with(&self.root) || self.root.starts_with(&partial) {
            return Err(Error::InvalidPath);
        }
        private_directory(&partial)?;
        let media = private_directory(&partial.join("media"))?;
        let document = self.document_bytes()?;
        write_identical(&partial.join(MANIFEST), &document)?;
        let mut exported_media = BTreeMap::new();
        for (name, info) in &self.receipt.original {
            if let Some(name) = name.strip_prefix("media/") {
                copy_verified(
                    &self.root.join("origin/media").join(name),
                    &media.join(name),
                    Some(info),
                )?;
                exported_media.insert(name.to_owned(), info.clone());
            }
        }
        for (name, info) in &self.receipt.media {
            copy_verified(
                &self.root.join("media").join(name),
                &media.join(name),
                Some(info),
            )?;
            exported_media.insert(name.clone(), info.clone());
        }
        let export = json!({"format":"nexus.feed.rollback","version":1,"accountID":self.state.context().account_id,
            "revision":self.revision(),"manifest":digest_bytes(&document),"media":exported_media});
        write_identical(
            &partial.join("rollback.json"),
            &serde_json::to_vec(&export).map_err(json_error)?,
        )?;
        sync_directory(&media)?;
        sync_directory(&partial)?;
        // Caller owns the private parent; no shell or external writer is involved.
        if fs::symlink_metadata(&target).is_ok() {
            return Err(Error::DestinationExists);
        }
        fs::rename(&partial, &target)?;
        sync_directory(&parent)?;
        Ok(())
    }
}

fn json_error(e: serde_json::Error) -> Error {
    Error::InvalidSource(e.to_string())
}
fn encode(state: &DocumentState, receipt: &Receipt) -> Result<Vec<u8>> {
    let mut envelope: Value =
        serde_json::from_slice(&state.snapshot_json()?).map_err(json_error)?;
    envelope["storageReceipt"] = serde_json::to_value(receipt).map_err(json_error)?;
    let bytes = serde_json::to_vec(&envelope).map_err(json_error)?;
    if bytes.len() > crate::limits::MAX_SNAPSHOT_BYTES * 2 {
        return Err(super::Error::SnapshotTooLarge.into());
    }
    Ok(bytes)
}
fn decode_receipt(bytes: &[u8], state: &DocumentState) -> Result<Receipt> {
    let envelope: Value = serde_json::from_slice(bytes).map_err(json_error)?;
    let receipt: Receipt = serde_json::from_value(
        envelope
            .get("storageReceipt")
            .cloned()
            .ok_or(Error::MissingSnapshot)?,
    )
    .map_err(json_error)?;
    if receipt.version != 1
        || receipt.account_id != state.context().account_id
        || !matches!(receipt.origin.as_str(), "seed" | "legacy")
    {
        return Err(Error::InvalidSource("incorrect receipt identity".into()));
    }
    Ok(receipt)
}
fn verify_receipt(root: &Path, receipt: &Receipt) -> Result<()> {
    owned_directories(root, receipt)?;
    if !receipt.original.contains_key(MANIFEST) {
        return Err(Error::MissingSnapshot);
    }
    for (name, info) in &receipt.original {
        let path = if name == MANIFEST || name == "seed-v1.json" {
            root.join("origin").join(name)
        } else if let Some(name) = name.strip_prefix("media/") {
            safe_name(name)?;
            root.join("origin/media").join(name)
        } else {
            return Err(Error::InvalidPath);
        };
        if hash_file(&path, MAX_FILE)? != *info {
            return Err(Error::MediaMismatch);
        }
    }
    for (name, info) in &receipt.media {
        safe_name(name)?;
        if hash_file(&root.join("media").join(name), MAX_FILE)? != *info {
            return Err(Error::MediaMismatch);
        }
    }
    Ok(())
}
fn owned_directories(root: &Path, receipt: &Receipt) -> Result<()> {
    plain_directory(root)?;
    plain_directory(&root.join("media"))?;
    plain_directory(&root.join("origin"))?;
    if receipt.original.keys().any(|key| key.starts_with("media/")) {
        plain_directory(&root.join("origin/media"))?;
    }
    Ok(())
}
fn reclaim_uncommitted(root: &Path, receipt: &Receipt) {
    if owned_directories(root, receipt).is_err() {
        return;
    }
    let Ok(entries) = fs::read_dir(root.join("media")) else {
        return;
    };
    for entry in entries.flatten() {
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        if receipt.media.contains_key(&name) {
            continue;
        }
        let candidate = name
            .strip_prefix('.')
            .and_then(|s| s.strip_suffix(".nexus-copy"))
            .unwrap_or(&name);
        let Some((id, extension)) = candidate.rsplit_once('.') else {
            continue;
        };
        let own_id = id.len() == 36
            && id.bytes().enumerate().all(|(i, b)| {
                if matches!(i, 8 | 13 | 18 | 23) {
                    b == b'-'
                } else {
                    b.is_ascii_hexdigit()
                }
            });
        if own_id
            && matches!(
                extension,
                "jpg" | "png" | "m4a" | "mp3" | "wav" | "mp4" | "mov"
            )
            && regular(&entry.path()).is_ok()
        {
            let _ = fs::remove_file(entry.path());
        }
    }
    let _ = sync_directory(&root.join("media"));
}
fn catalog(state: &DocumentState) -> Result<&Vec<Value>> {
    state
        .document()
        .get("media")
        .and_then(Value::as_array)
        .ok_or(Error::MediaMismatch)
}
fn validate_catalog(state: &DocumentState, files: &BTreeMap<String, FileReceipt>) -> Result<()> {
    for item in catalog(state)? {
        let name = media_name(item)?;
        let expected = files.get(&name).ok_or(Error::MediaMismatch)?;
        if item.get("byteCount").and_then(Value::as_u64) != Some(expected.size) {
            return Err(Error::MediaMismatch);
        }
    }
    Ok(())
}
fn same_descriptor(a: &Value, b: &Value) -> bool {
    // Swift's decoder supplies a default kind for pre-kind photos. Unknown
    // fields survive in the document without preventing existing DTO access.
    [
        "id",
        "relativePath",
        "width",
        "height",
        "byteCount",
        "mimeType",
    ]
    .iter()
    .all(|k| a.get(k).unwrap_or(&Value::Null) == b.get(k).unwrap_or(&Value::Null))
        && ["durationSeconds", "waveform"].iter().all(|k| {
            equivalent_numeric(
                a.get(k).unwrap_or(&Value::Null),
                b.get(k).unwrap_or(&Value::Null),
            )
        })
        && a.get("kind").and_then(Value::as_str).unwrap_or("photo")
            == b.get("kind").and_then(Value::as_str).unwrap_or("photo")
}
fn equivalent_numeric(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::Number(a), Value::Number(b)) => a.as_f64() == b.as_f64(),
        (Value::Array(a), Value::Array(b)) => {
            a.len() == b.len() && a.iter().zip(b).all(|(a, b)| equivalent_numeric(a, b))
        }
        _ => a == b,
    }
}
fn media_name(item: &Value) -> Result<String> {
    let name = item
        .get("relativePath")
        .and_then(Value::as_str)
        .ok_or(Error::MediaMismatch)?;
    safe_name(name)?;
    Ok(name.to_string())
}
fn safe_name(name: &str) -> Result<()> {
    if name.is_empty()
        || name == "."
        || name == ".."
        || name.contains(['/', '\\', '\0'])
        || name.len() > 255
    {
        return Err(Error::InvalidPath);
    }
    Ok(())
}
fn plain_directory(path: &Path) -> Result<PathBuf> {
    let meta = fs::symlink_metadata(path)?;
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return Err(Error::InvalidPath);
    }
    Ok(fs::canonicalize(path)?)
}
fn private_directory(path: &Path) -> Result<PathBuf> {
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.is_dir() && !meta.file_type().is_symlink() => {}
        Ok(_) => return Err(Error::InvalidPath),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            let parent = path.parent().ok_or(Error::InvalidPath)?;
            if !parent.as_os_str().is_empty() {
                private_directory(parent)?;
            }
            let mut builder = fs::DirBuilder::new();
            #[cfg(unix)]
            {
                use std::os::unix::fs::DirBuilderExt;
                builder.mode(0o700);
            }
            builder.create(path)?;
        }
        Err(e) => return Err(e.into()),
    }
    plain_directory(path)
}
fn source_manifest(source: &Path) -> Result<Option<Vec<u8>>> {
    for entry in fs::read_dir(source)? {
        let entry = entry?;
        if entry.file_name() != MANIFEST && entry.file_name() != "media" {
            return Err(Error::InvalidSource("unexpected account file".into()));
        }
    }
    match fs::symlink_metadata(source.join(MANIFEST)) {
        Ok(_) => Ok(Some(read_bounded(
            &source.join(MANIFEST),
            crate::limits::MAX_SNAPSHOT_BYTES as u64,
        )?)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            let media = source.join("media");
            match fs::symlink_metadata(&media) {
                Ok(_) => {
                    if !list_files(&plain_directory(&media)?)?.is_empty() {
                        return Err(Error::MissingSource);
                    }
                }
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                Err(e) => return Err(e.into()),
            }
            Ok(None)
        }
        Err(e) => Err(e.into()),
    }
}
fn list_files(path: &Path) -> Result<Vec<String>> {
    let mut names = Vec::new();
    for entry in fs::read_dir(path)? {
        let entry = entry?;
        let name = entry
            .file_name()
            .into_string()
            .map_err(|_| Error::InvalidPath)?;
        safe_name(&name)?;
        regular(&entry.path())?;
        names.push(name);
    }
    names.sort();
    Ok(names)
}
fn regular(path: &Path) -> Result<Metadata> {
    let meta = fs::symlink_metadata(path)?;
    if !meta.is_file() || meta.file_type().is_symlink() {
        return Err(Error::InvalidPath);
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if meta.nlink() != 1 {
            return Err(Error::InvalidPath);
        }
    }
    Ok(meta)
}
fn unchanged(a: &Metadata, b: &Metadata) -> bool {
    if a.len() != b.len() || a.modified().ok() != b.modified().ok() {
        return false;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if a.dev() != b.dev()
            || a.ino() != b.ino()
            || b.nlink() != 1
            || a.ctime() != b.ctime()
            || a.ctime_nsec() != b.ctime_nsec()
        {
            return false;
        }
    }
    true
}
fn opened(path: &Path, max: u64) -> Result<(File, Metadata)> {
    let before = regular(path)?;
    if before.len() > max {
        return Err(Error::InvalidSource("file exceeds supported size".into()));
    }
    let file = File::open(path)?;
    if !unchanged(&before, &file.metadata()?) || !unchanged(&before, &regular(path)?) {
        return Err(Error::SourceChanged);
    }
    Ok((file, before))
}
fn read_bounded(path: &Path, max: u64) -> Result<Vec<u8>> {
    let (file, before) = opened(path, max)?;
    let mut bytes = Vec::new();
    file.take(max + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 != before.len() || !unchanged(&before, &regular(path)?) {
        return Err(Error::SourceChanged);
    }
    Ok(bytes)
}
fn digest_bytes(bytes: &[u8]) -> FileReceipt {
    FileReceipt {
        size: bytes.len() as u64,
        sha256: format!("{:x}", Sha256::digest(bytes)),
    }
}
fn hash_file(path: &Path, max: u64) -> Result<FileReceipt> {
    let (mut file, before) = opened(path, max)?;
    let mut hash = Sha256::new();
    let mut size = 0;
    let mut buffer = [0u8; 64 * 1024];
    loop {
        let n = file.read(&mut buffer)?;
        if n == 0 {
            break;
        }
        size += n as u64;
        if size > max {
            return Err(Error::SourceChanged);
        }
        hash.update(&buffer[..n]);
    }
    if size != before.len()
        || !unchanged(&before, &regular(path)?)
        || !unchanged(&before, &file.metadata()?)
    {
        return Err(Error::SourceChanged);
    }
    Ok(FileReceipt {
        size,
        sha256: format!("{:x}", hash.finalize()),
    })
}
fn private_file(path: &Path) -> Result<File> {
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    Ok(options.open(path)?)
}
fn write_identical(path: &Path, bytes: &[u8]) -> Result<()> {
    if fs::symlink_metadata(path).is_ok() {
        if hash_file(path, MAX_FILE)? != digest_bytes(bytes) {
            return Err(Error::SourceChanged);
        }
        return Ok(());
    }
    let partial = path.with_file_name(format!(
        ".{}.nexus-copy",
        path.file_name()
            .and_then(|s| s.to_str())
            .ok_or(Error::InvalidPath)?
    ));
    if fs::symlink_metadata(&partial).is_ok() {
        regular(&partial)?;
        fs::remove_file(&partial)?;
    }
    let mut file = private_file(&partial)?;
    file.write_all(bytes)?;
    file.sync_all()?;
    if fs::symlink_metadata(path).is_ok() {
        return Err(Error::SourceChanged);
    }
    fs::rename(partial, path)?;
    sync_directory(path.parent().ok_or(Error::InvalidPath)?)?;
    Ok(())
}
fn copy_verified(
    source: &Path,
    destination: &Path,
    expected: Option<&FileReceipt>,
) -> Result<FileReceipt> {
    let expected = match expected {
        Some(info) => info.clone(),
        None => hash_file(source, MAX_FILE)?,
    };
    if fs::symlink_metadata(destination).is_ok() {
        if hash_file(destination, MAX_FILE)? != expected {
            return Err(Error::SourceChanged);
        }
        return Ok(expected);
    }
    let partial = destination.with_file_name(format!(
        ".{}.nexus-copy",
        destination
            .file_name()
            .and_then(|s| s.to_str())
            .ok_or(Error::InvalidPath)?
    ));
    if fs::symlink_metadata(&partial).is_ok() {
        regular(&partial)?;
        fs::remove_file(&partial)?;
    }
    let (mut input, before) = opened(source, MAX_FILE)?;
    let mut output = private_file(&partial)?;
    let mut hash = Sha256::new();
    let mut size = 0;
    let mut buffer = [0u8; 64 * 1024];
    loop {
        let n = input.read(&mut buffer)?;
        if n == 0 {
            break;
        }
        size += n as u64;
        if size > MAX_FILE {
            return Err(Error::SourceChanged);
        }
        output.write_all(&buffer[..n])?;
        hash.update(&buffer[..n]);
    }
    let actual = FileReceipt {
        size,
        sha256: format!("{:x}", hash.finalize()),
    };
    if actual != expected
        || !unchanged(&before, &regular(source)?)
        || !unchanged(&before, &input.metadata()?)
    {
        return Err(Error::SourceChanged);
    }
    output.sync_all()?;
    if fs::symlink_metadata(destination).is_ok() {
        return Err(Error::SourceChanged);
    }
    fs::rename(partial, destination)?;
    sync_directory(destination.parent().ok_or(Error::InvalidPath)?)?;
    Ok(actual)
}
fn sync_directory(path: &Path) -> Result<()> {
    File::open(path)?.sync_all()?;
    Ok(())
}
