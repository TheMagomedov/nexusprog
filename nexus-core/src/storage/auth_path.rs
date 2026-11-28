//! Metadata-only observations for a caller-owned, non-replaced private directory.
//!
//! These observations are NOT OS custody capabilities: they do not pin directory
//! entries, eliminate TOCTOU, authorize recovery, or establish native protection.
//! No DB descriptor is opened here. Closing an independently opened DB descriptor
//! could release another same-process SQLite connection's POSIX locks.
//!
//! The native route remains blocked pending the coordinated hot-journal recovery
//! and directory-custody contracts described by the private design document.

use std::fs;
use std::path::Component;
use std::path::Path;
use std::path::PathBuf;

use rusqlite::OpenFlags;

#[cfg(unix)]
use std::os::unix::fs::MetadataExt;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum PathError {
    UnsupportedPlatform,
    InvalidPath,
    Unavailable,
    NotPrivate,
    OwnerMismatch,
    LinkedOrSpecialFile,
    AlreadyExists,
    MissingDatabase,
    Changed,
    UnsupportedWal,
    RecoveryRequired,
}

#[derive(Clone, Debug, Eq, PartialEq)]
struct Identity {
    device: u64,
    inode: u64,
    owner: u32,
    group: u32,
    mode: u32,
}

/// A previous metadata snapshot, not a proof that the path cannot change later.
/// The caller must own the directory and prohibit every cooperating participant
/// from renaming/replacing its ancestry, database, or sidecar entries while live.
#[derive(Clone, Debug)]
pub struct PathObservation {
    path: PathBuf,
    ancestors: Vec<Identity>,
    database: Option<Identity>,
}

impl PathObservation {
    pub(super) fn after_exclusive_creation(&self) -> Result<Self, PathError> {
        if self.database.is_some() {
            return Err(PathError::AlreadyExists);
        }
        let created = Self::existing(&self.path)?;
        if created.ancestors != self.ancestors {
            return Err(PathError::Changed);
        }
        Ok(created)
    }
    // Exclusive admission may preserve a journal without granting SQL recovery.
    pub(super) fn existing_identity_only(path: &Path) -> Result<Self, PathError> {
        inspect(path, true, false)
    }
    /// Observes an existing private regular DB. Does not open or read its bytes.
    pub fn existing(path: &Path) -> Result<Self, PathError> {
        inspect(path, true, true)
    }

    /// Observes absence only. Does not create a file or authorize overwrite.
    /// The eventual creator must still use create_new with mode 0600 and verify
    /// the returned file's identity; absence here is not a reservation.
    pub fn for_creation(path: &Path) -> Result<Self, PathError> {
        inspect(path, false, true)
    }

    /// Repeats the full preflight. Any rollback journal stops independent opening
    /// and requires a future recovery coordinator; it must never be deleted here.
    pub fn revalidate(&self) -> Result<(), PathError> {
        self.compare(inspect(&self.path, self.database.is_some(), true)?)
    }

    /// Rechecks identity without inspecting sidecars, for an already-open SQLite
    /// connection which may own a live journal. This does NOT authorize opening
    /// another connection or recovering a journal and does not stop rename races.
    pub fn revalidate_identity(&self) -> Result<(), PathError> {
        self.compare(inspect(&self.path, self.database.is_some(), false)?)
    }

    fn compare(&self, actual: Self) -> Result<(), PathError> {
        if self.ancestors == actual.ancestors && self.database == actual.database {
            Ok(())
        } else {
            Err(PathError::Changed)
        }
    }
}

/// Flags for an explicitly supplied regular DB. NOFOLLOW is additional defense,
/// not a descriptor-relative open or a guarantee against ancestor replacement.
/// A caller still performs preflight, SQL identity validation, and post-open
/// identity observation; this helper does not expose a general raw SQL handle.
pub fn existing_sqlite_flags() -> OpenFlags {
    OpenFlags::SQLITE_OPEN_READ_WRITE
        | OpenFlags::SQLITE_OPEN_NO_MUTEX
        | OpenFlags::SQLITE_OPEN_NOFOLLOW
}

#[cfg(not(unix))]
fn inspect(_: &Path, _: bool, _: bool) -> Result<PathObservation, PathError> {
    Err(PathError::UnsupportedPlatform)
}

#[cfg(unix)]
fn inspect(
    path: &Path,
    expect_existing: bool,
    check_sidecars: bool,
) -> Result<PathObservation, PathError> {
    // Path::components normalizes interior '.', so reject lexical aliases too.
    // The native caller supplies a UTF-8 container path. Non-UTF-8 aliases are
    // rejected rather than normalized through a lossy string representation.
    let bytes = path.to_str().ok_or(PathError::InvalidPath)?.as_bytes();
    if !path.is_absolute()
        || bytes.contains(&0)
        || bytes[1..]
            .split(|byte| *byte == b'/')
            .any(|part| part.is_empty() || part == b"." || part == b"..")
    {
        return Err(PathError::InvalidPath);
    }
    let parent = path.parent().ok_or(PathError::InvalidPath)?;
    if parent == Path::new("/") || path.file_name().is_none() {
        return Err(PathError::InvalidPath);
    }
    let mut ancestors = Vec::new();
    let mut prefix = PathBuf::new();
    for component in parent.components() {
        match component {
            Component::RootDir | Component::Normal(_) => prefix.push(component.as_os_str()),
            _ => return Err(PathError::InvalidPath),
        }
        let metadata = fs::symlink_metadata(&prefix).map_err(|_| PathError::Unavailable)?;
        if !metadata.is_dir() || metadata.file_type().is_symlink() {
            return Err(PathError::LinkedOrSpecialFile);
        }
        ancestors.push(identity(&metadata));
    }
    let directory = ancestors.last().ok_or(PathError::InvalidPath)?;
    if directory.mode & 0o7777 != 0o700 {
        return Err(PathError::NotPrivate);
    }
    let database = match fs::symlink_metadata(path) {
        Ok(metadata) => {
            validate_file(&metadata, directory.owner)?;
            if !expect_existing {
                return Err(PathError::AlreadyExists);
            }
            Some(identity(&metadata))
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            if expect_existing {
                return Err(PathError::MissingDatabase);
            }
            None
        }
        Err(_) => return Err(PathError::Unavailable),
    };
    if check_sidecars {
        preflight_sidecars(path, directory.owner)?;
    }
    Ok(PathObservation {
        path: path.to_path_buf(),
        ancestors,
        database,
    })
}

#[cfg(unix)]
fn identity(metadata: &fs::Metadata) -> Identity {
    Identity {
        device: metadata.dev(),
        inode: metadata.ino(),
        owner: metadata.uid(),
        group: metadata.gid(),
        mode: metadata.mode(),
    }
}

#[cfg(unix)]
fn validate_file(metadata: &fs::Metadata, owner: u32) -> Result<(), PathError> {
    if !metadata.is_file() || metadata.file_type().is_symlink() || metadata.nlink() != 1 {
        return Err(PathError::LinkedOrSpecialFile);
    }
    if metadata.mode() & 0o7777 != 0o600 {
        return Err(PathError::NotPrivate);
    }
    if metadata.uid() != owner {
        return Err(PathError::OwnerMismatch);
    }
    Ok(())
}

#[cfg(unix)]
fn preflight_sidecars(path: &Path, owner: u32) -> Result<(), PathError> {
    for suffix in ["-wal", "-shm", "-journal"] {
        let mut filename = path
            .file_name()
            .ok_or(PathError::InvalidPath)?
            .to_os_string();
        filename.push(suffix);
        match fs::symlink_metadata(path.with_file_name(filename)) {
            Ok(metadata) => {
                validate_file(&metadata, owner)?;
                return Err(if suffix == "-journal" {
                    PathError::RecoveryRequired
                } else {
                    PathError::UnsupportedWal
                });
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(_) => return Err(PathError::Unavailable),
        }
    }
    Ok(())
}

#[cfg(all(test, unix))]
mod tests;
