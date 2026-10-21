//! Read-only native export intake. Originals and exact record bytes are retained
//! separately from projections; importing never activates sending or the UI.
use super::*;
use serde::Deserialize;
use std::collections::BTreeSet;
use std::fs::{self, OpenOptions};
use std::io::{BufRead, BufReader, Read, Write};
use std::path::Component;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Manifest {
    format: String,
    version: u32,
    context: DraftContext,
    captured_at_milliseconds: i64,
    files: Vec<Entry>,
}
#[derive(Deserialize)]
struct Entry {
    kind: String,
    path: String,
    sha256: String,
    bytes: u64,
    records: Option<u64>,
}

impl MessagingRepository {
    pub(super) fn validate_origins(&self) -> Result<()> {
        let mut query = self.connection.prepare(
            "SELECT snapshot_id,length(manifest),manifest FROM origins ORDER BY snapshot_id",
        )?;
        let mut rows = query.query([])?;
        while let Some(row) = rows.next()? {
            let id: String = row.get(0)?;
            let length: i64 = row.get(1)?;
            if id.len() != 64
                || !id.bytes().all(|v| v.is_ascii_hexdigit())
                || length < 0
                || length as usize > MAX_RECORD
            {
                return Err(Error::InvalidDatabase);
            }
            let bytes: Vec<u8> = row.get(2)?;
            if digest(&bytes) != id {
                return Err(Error::InvalidDatabase);
            }
            parse(&bytes)?;
            let manifest: Manifest =
                serde_json::from_slice(&bytes).map_err(|_| Error::InvalidDatabase)?;
            if manifest.context != self.context
                || manifest.format != "nexus.messaging.export"
                || manifest.version != 1
            {
                return Err(Error::InvalidDatabase);
            }
            let origin = self
                .path
                .parent()
                .ok_or(Error::InvalidDatabase)?
                .join(format!("origin-{id}"));
            require_directory(&origin)?;
            if read_file(&origin.join("export.json"), MAX_RECORD as u64)? != bytes {
                return Err(Error::SourceChanged);
            }
            validate_manifest(&origin, &manifest)?;
        }
        Ok(())
    }

    /// Copy a verified native export to immutable recovery storage, then import
    /// all indexed data in one transaction. An existing populated destination
    /// cannot be merged with a different native snapshot by this API.
    pub fn import_package(&mut self, source: impl AsRef<Path>) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            let source = source.as_ref();
            require_directory(source)?;
            let source = fs::canonicalize(source)?;
            let manifest_bytes = read_file(&source.join("export.json"), MAX_RECORD as u64)?;
            let manifest_value = parse(&manifest_bytes)?;
            let manifest: Manifest = serde_json::from_slice(&manifest_bytes)
                .map_err(|_| Error::InvalidInput("invalid manifest"))?;
            if manifest.format != "nexus.messaging.export" || manifest.version != 1 {
                return Err(Error::InvalidInput("unsupported export"));
            }
            if manifest.context != self.context {
                return Err(Error::WrongOwner);
            }
            validate_manifest(&source, &manifest)?;
            let id = digest(&manifest_bytes);
            let root = self
                .path
                .parent()
                .ok_or(Error::InvalidInput("missing database parent"))?;
            if root.starts_with(&source) || source.starts_with(root.join(format!("origin-{id}"))) {
                return Err(Error::InvalidInput("overlapping import paths"));
            }
            let origin = root.join(format!("origin-{id}"));
            preserve_origin(&source, &origin, &manifest, &manifest_bytes)?;
            // Process the verified immutable copy, not changing caller files.
            validate_manifest(&origin, &manifest)?;
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            let previous: Option<Vec<u8>> = tx
                .query_row(
                    "SELECT manifest FROM origins WHERE snapshot_id=?1",
                    [&id],
                    |r| r.get(0),
                )
                .optional()?;
            if let Some(previous) = previous {
                if previous != manifest_bytes {
                    return Err(Error::ImportConflict);
                }
                let result = import_result(&tx, &id)?;
                validate_schema(&tx, &self.context)?;
                tx.commit()?;
                return Ok(result);
            }
            for table in [
                "messages",
                "draft_slots",
                "outbox",
                "operations",
                "origins",
                "source_records",
            ] {
                let count: i64 =
                    tx.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))?;
                if count != 0 {
                    return Err(Error::ImportConflict);
                }
            }
            tx.execute(
                "INSERT INTO origins VALUES (?1,?2)",
                params![id, manifest_bytes],
            )?;
            // Messages precede pending references regardless of manifest order.
            for kind in ["messages", "drafts", "pending", "rawTables", "resources"] {
                let entries = manifest.files.iter().filter(|e| e.kind == kind);
                let mut ordinal = 0i64;
                for entry in entries {
                    stream_records(&origin.join(&entry.path), entry, |raw, value| {
                        match kind {
                            "messages" => {
                                let scope = scope_from_document(&value)?;
                                scope.validate_owner(&self.context)?;
                                let record = MessageRecord::from_document(&scope, value.clone())?;
                                insert_message(&tx, &scope, &record)?;
                            }
                            "drafts" => {
                                let scope: DraftScope =
                                    serde_json::from_value(value["scope"].clone())
                                        .map_err(|_| Error::InvalidInput("invalid draft scope"))?;
                                let (key, scope_bytes) =
                                    drafts::scope_identity(&self.context, &scope)?;
                                let mut state = DraftState::new(self.context.clone())?;
                                state.execute(&scope,json!({"op":"save","operationID":format!("import:{id}:{ordinal}"),"expectedRevision":0,"atMilliseconds":manifest.captured_at_milliseconds,"document":value["document"]}))?;
                                persist_draft(&tx, &key, &scope_bytes, 0, &state)?;
                            }
                            "pending" => {
                                let key = value["messageKey"]
                                    .as_str()
                                    .ok_or(Error::InvalidInput("invalid pending message"))?;
                                let bytes = read_payload(&tx, "messages", key)?
                                    .ok_or(Error::InvalidInput("missing pending message"))?;
                                if bytes.len() > MAX_RECORD {
                                    return Err(Error::InvalidDatabase);
                                }
                                let document = parse(&bytes)?;
                                let scope = scope_from_document(&document)?;
                                let record = MessageRecord::from_document(&scope, document)?;
                                let pending = OutboxRecord::import_pending(
                                    &scope,
                                    &record,
                                    value.clone(),
                                    manifest.captured_at_milliseconds,
                                )?;
                                insert_outbox(&tx, &pending)?;
                            }
                            _ => {}
                        }
                        tx.execute(
                            "INSERT INTO source_records VALUES (?1,?2,?3,?4)",
                            params![id, kind, ordinal, raw],
                        )?;
                        ordinal = ordinal
                            .checked_add(1)
                            .ok_or(super::super::Error::CounterExhausted)?;
                        Ok(())
                    })?;
                }
            }
            // Detect copy tampering before publishing the entire import.
            validate_manifest(&origin, &manifest)?;
            advance(&tx)?;
            let result = import_result(&tx, &id)?;
            validate_schema(&tx, &self.context)?;
            tx.commit()?;
            let _ = manifest_value; // parsed separately to reject duplicate keys.
            Ok(result)
        })();
        self.finish(result)
    }

    pub fn source_record(
        &self,
        snapshot_id: &str,
        kind: &str,
        ordinal: i64,
    ) -> Result<Option<Vec<u8>>> {
        self.ready()?;
        let mut statement=self.connection.prepare("SELECT length(payload),payload FROM source_records WHERE snapshot_id=?1 AND kind=?2 AND ordinal=?3")?;
        let mut rows = statement.query(params![snapshot_id, kind, ordinal])?;
        let Some(row) = rows.next()? else {
            return Ok(None);
        };
        let length: i64 = row.get(0)?;
        if length < 0 || length as usize > MAX_RECORD {
            return Err(Error::InvalidDatabase);
        }
        Ok(Some(row.get(1)?))
    }
}

fn scope_from_document(document: &Value) -> Result<MessageScope> {
    serde_json::from_value(json!({"accountID":document["accountID"],"actorID":document["actorID"],"chatID":document["chatID"],"threadID":document["threadID"],"lane":document["lane"]})).map_err(|_|Error::InvalidInput("invalid message scope"))
}
fn import_result(connection: &Connection, id: &str) -> Result<Value> {
    let count = |table: &str| -> Result<i64> {
        Ok(connection.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))?)
    };
    Ok(
        json!({"snapshotID":id,"revision":revision(connection)?,"messages":count("messages")?,"drafts":count("draft_slots")?,"pending":count("outbox")?,"sourceRecords":count("source_records")?,"qualificationOnly":true,"activeWriterChanged":false}),
    )
}
fn require_directory(path: &Path) -> Result<()> {
    let meta = fs::symlink_metadata(path)?;
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return Err(Error::InvalidInput("invalid directory"));
    }
    Ok(())
}
fn private_directory(path: &Path) -> Result<()> {
    match fs::create_dir(path) {
        Ok(()) => {
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                fs::set_permissions(path, fs::Permissions::from_mode(0o700))?;
            }
        }
        Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
        Err(e) => return Err(e.into()),
    }
    require_directory(path)
}
fn safe_path(path: &str) -> Result<()> {
    if path.is_empty()
        || path.contains('\\')
        || !Path::new(path)
            .components()
            .all(|v| matches!(v, Component::Normal(_)))
    {
        return Err(Error::InvalidInput("invalid export path"));
    }
    Ok(())
}
fn read_file(path: &Path, limit: u64) -> Result<Vec<u8>> {
    reject_special(path)?;
    let file = File::open(path)?;
    super::super::verify_file_identity(path, &file)?;
    if file.metadata()?.len() > limit {
        return Err(Error::InvalidInput("file too large"));
    }
    let mut bytes = Vec::new();
    (&file).take(limit + 1).read_to_end(&mut bytes)?;
    super::super::verify_file_identity(path, &file)?;
    if bytes.len() as u64 > limit {
        return Err(Error::InvalidInput("file too large"));
    }
    Ok(bytes)
}
fn validate_manifest(root: &Path, manifest: &Manifest) -> Result<()> {
    if manifest.files.len() > 100_000 {
        return Err(Error::InvalidInput("too many export files"));
    }
    let mut expected = BTreeSet::from([String::from("export.json")]);
    let mut kinds = BTreeSet::new();
    for entry in &manifest.files {
        safe_path(&entry.path)?;
        if !expected.insert(entry.path.clone())
            || entry.sha256.len() != 64
            || !entry.sha256.bytes().all(|v| v.is_ascii_hexdigit())
        {
            return Err(Error::InvalidInput("invalid file receipt"));
        }
        if ![
            "messages",
            "drafts",
            "pending",
            "rawTables",
            "resources",
            "media",
        ]
        .contains(&entry.kind.as_str())
        {
            return Err(Error::InvalidInput("unknown stream kind"));
        }
        kinds.insert(entry.kind.as_str());
        if entry.kind != "media" && entry.records.is_none() {
            return Err(Error::InvalidInput("missing record count"));
        }
        verify_file(root, &entry.path, entry)?;
    }
    if !["messages", "drafts", "pending", "rawTables", "resources"]
        .iter()
        .all(|kind| kinds.contains(kind))
    {
        return Err(Error::InvalidInput("missing export stream"));
    }
    let mut actual = BTreeSet::new();
    walk(root, root, &mut actual)?;
    if actual != expected {
        return Err(Error::InvalidInput("unexpected export files"));
    }
    Ok(())
}
fn walk(root: &Path, path: &Path, files: &mut BTreeSet<String>) -> Result<()> {
    require_directory(path)?;
    for entry in fs::read_dir(path)? {
        let path = entry?.path();
        let meta = fs::symlink_metadata(&path)?;
        if meta.is_dir() {
            walk(root, &path, files)?;
        } else if meta.is_file() {
            let relative = path
                .strip_prefix(root)
                .map_err(|_| Error::InvalidInput("invalid export root"))?
                .to_str()
                .ok_or(Error::InvalidInput("non-UTF8 export path"))?;
            files.insert(relative.to_owned());
        } else {
            return Err(Error::InvalidInput("special export file"));
        }
    }
    Ok(())
}
fn verify_file(root: &Path, path: &str, entry: &Entry) -> Result<()> {
    let mut full = root.to_path_buf();
    let parts = Path::new(path).components().collect::<Vec<_>>();
    for (index, part) in parts.iter().enumerate() {
        full.push(part.as_os_str());
        if index + 1 < parts.len() {
            require_directory(&full)?;
        }
    }
    reject_special(&full)?;
    let mut file = File::open(&full)?;
    super::super::verify_file_identity(&full, &file)?;
    let size = file.metadata()?.len();
    if size != entry.bytes {
        return Err(Error::SourceChanged);
    }
    let mut hash = Sha256::new();
    let mut buffer = [0u8; 65536];
    let mut total = 0u64;
    loop {
        let count = file.read(&mut buffer)?;
        if count == 0 {
            break;
        }
        hash.update(&buffer[..count]);
        total += count as u64;
    }
    super::super::verify_file_identity(&full, &file)?;
    let actual: String = hash.finalize().iter().map(|v| format!("{v:02x}")).collect();
    if total != entry.bytes || actual != entry.sha256 {
        return Err(Error::SourceChanged);
    }
    Ok(())
}
fn preserve_origin(
    source: &Path,
    origin: &Path,
    manifest: &Manifest,
    manifest_bytes: &[u8],
) -> Result<()> {
    if origin.exists() {
        require_directory(origin)?;
        if read_file(&origin.join("export.json"), MAX_RECORD as u64)? != manifest_bytes {
            return Err(Error::SourceChanged);
        }
        return validate_manifest(origin, manifest);
    }
    let staging = origin.with_extension("partial");
    private_directory(&staging)?;
    // Only this manifest's private, unpublished files may be resumed. Never
    // repair a completed origin or a directory with unrelated entries.
    let mut existing = BTreeSet::new();
    walk(&staging, &staging, &mut existing)?;
    let expected = manifest
        .files
        .iter()
        .map(|e| e.path.clone())
        .chain(std::iter::once("export.json".into()))
        .collect::<BTreeSet<_>>();
    if !existing.is_subset(&expected) {
        return Err(Error::InvalidInput("unrecognized partial import"));
    }
    for entry in &manifest.files {
        let target = staging.join(&entry.path);
        let parent = target
            .parent()
            .ok_or(Error::InvalidInput("invalid target"))?;
        let mut current = staging.clone();
        for part in parent
            .strip_prefix(&staging)
            .map_err(|_| Error::InvalidInput("invalid target"))?
            .components()
        {
            current.push(part.as_os_str());
            private_directory(&current)?;
        }
        if target.exists() {
            match verify_file(&staging, &entry.path, entry) {
                Ok(()) => continue,
                Err(Error::SourceChanged) => fs::remove_file(&target)?,
                Err(e) => return Err(e),
            }
        }
        let input_path = source.join(&entry.path);
        let mut input = File::open(&input_path)?;
        super::super::verify_file_identity(&input_path, &input)?;
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut output = options.open(&target)?;
        std::io::copy(&mut input, &mut output)?;
        output.sync_all()?;
        super::super::verify_file_identity(&input_path, &input)?;
        verify_file(&staging, &entry.path, entry)?;
    }
    let target = staging.join("export.json");
    if target.exists() && read_file(&target, MAX_RECORD as u64)? != manifest_bytes {
        fs::remove_file(&target)?;
    }
    if !target.exists() {
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut file = options.open(target)?;
        file.write_all(manifest_bytes)?;
        file.sync_all()?;
    }
    validate_manifest(&staging, manifest)?;
    validate_manifest(source, manifest)?;
    if read_file(&source.join("export.json"), MAX_RECORD as u64)? != manifest_bytes {
        return Err(Error::SourceChanged);
    }
    // File fsync alone does not persist entries in nested media directories.
    // Publish only after every directory entry is durable, deepest first.
    let mut directories = BTreeSet::new();
    for entry in &manifest.files {
        let mut parent = Path::new(&entry.path).parent();
        while let Some(path) = parent {
            if path.as_os_str().is_empty() {
                break;
            }
            directories.insert(path.to_path_buf());
            parent = path.parent();
        }
    }
    let mut directories = directories.into_iter().collect::<Vec<_>>();
    directories.sort_by_key(|path| std::cmp::Reverse(path.components().count()));
    for directory in directories {
        let path = staging.join(directory);
        require_directory(&path)?;
        File::open(path)?.sync_all()?;
    }
    File::open(&staging)?.sync_all()?;
    fs::rename(&staging, origin)?;
    File::open(
        origin
            .parent()
            .ok_or(Error::InvalidInput("missing parent"))?,
    )?
    .sync_all()?;
    Ok(())
}
fn stream_records(
    path: &Path,
    entry: &Entry,
    mut consume: impl FnMut(&[u8], Value) -> Result<()>,
) -> Result<()> {
    let file = File::open(path)?;
    super::super::verify_file_identity(path, &file)?;
    let mut reader = BufReader::new(file);
    let mut count = 0u64;
    loop {
        let mut raw = Vec::new();
        let read = (&mut reader)
            .take(MAX_RECORD as u64 + 1)
            .read_until(b'\n', &mut raw)?;
        if read == 0 {
            break;
        }
        if raw.len() > MAX_RECORD || raw.iter().all(u8::is_ascii_whitespace) {
            return Err(Error::InvalidInput("invalid export record"));
        }
        let value = parse(&raw)?;
        consume(&raw, value)?;
        count = count
            .checked_add(1)
            .ok_or(super::super::Error::CounterExhausted)?;
    }
    super::super::verify_file_identity(path, reader.get_ref())?;
    if Some(count) != entry.records {
        return Err(Error::SourceChanged);
    }
    Ok(())
}
