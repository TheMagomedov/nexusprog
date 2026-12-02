//! Cooperative multi-connection filesystem lease, not an auth activation proof.
//!
//! The caller owns a trusted private directory and prohibits replacement of its
//! ancestors, DB, journals and permanent lock file while any lease is live.
//! This advisory protocol does not protect against hostile filesystem mutation.
//! It opens only the separate lock file, never an additional DB descriptor.
//! Recovery qualification and native routing remain deliberately unavailable.

use super::OwnershipLock;
use super::auth_path::PathError;
use super::auth_path::PathObservation;
use std::fs;
use std::fs::File;
use std::fs::OpenOptions;
use std::os::unix::fs::MetadataExt;
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;
use std::path::PathBuf;

#[derive(Debug, Clone, Copy, Eq, PartialEq)]
pub enum CustodyError {
    Path(PathError),
    Busy,
    InvalidLockFile,
    LockIdentityChanged,
    Unavailable,
}
impl From<PathError> for CustodyError {
    fn from(value: PathError) -> Self {
        Self::Path(value)
    }
}

#[derive(Debug, Clone, Copy, Eq, PartialEq)]
pub enum RecoveryObservation {
    /// No journal seen now; SQL identity/recovery is still not authorized.
    NoRollbackJournalObserved,
    /// Private rollback journal retained exactly as it is; no recovery executed.
    RollbackJournalRetained,
}

#[derive(Clone, Debug, Eq, PartialEq)]
struct LockIdentity {
    device: u64,
    inode: u64,
    owner: u32,
    group: u32,
    mode: u32,
}

struct Lease {
    database_path: PathBuf,
    observed_path: PathObservation,
    lock_path: PathBuf,
    lock_identity: LockIdentity,
    lock: OwnershipLock,
}

/// Shared filesystem participation only. Keep this lease alive until after the
/// associated SQLite connection is closed. No cloning, FD export or upgrade is
/// provided. A lease is NOT proof that a later SQL read cannot perform recovery.
pub struct SharedLease(Lease);

/// Exclusive nonblocking admission only. This does not repair/delete/recover a
/// journal or qualify the DB's schema. Close it before a separate shared attempt;
/// no conversion or atomic downgrade promise is provided.
pub struct MaintenanceLease(Lease);

impl SharedLease {
    pub fn try_acquire(database: &Path) -> Result<Self, CustodyError> {
        let observed = PathObservation::existing(database)?;
        let lease = acquire(database, observed, true)?;
        // An already observed journal cannot be ignored because a shared flock
        // succeeded. This is still a snapshot, not concurrent startup recovery.
        lease.observed_path.revalidate()?;
        Ok(Self(lease))
    }

    pub fn verify_identity(&self) -> Result<(), CustodyError> {
        self.0.verify_identity()
    }

    /// Additional observation, not authorization for independent SQL opening.
    pub fn check_independent_open_preconditions(&self) -> Result<(), CustodyError> {
        self.0.verify_identity()?;
        self.0.observed_path.revalidate()?;
        Ok(())
    }
}

impl MaintenanceLease {
    // Only a storage session may create the DB under this already-held exclusive
    // lease. It must use Executor::create_guarded and then bind the validated result.
    pub(super) fn for_exclusive_creation(database: &Path) -> Result<Self, CustodyError> {
        let observed = PathObservation::for_creation(database)?;
        Ok(Self(acquire(database, observed, false)?))
    }

    /// Reserves an absent database while the platform provisions its separate
    /// installation identity. Only the permanent cooperative lock can be created.
    pub fn reserve_new_installation(database: &Path) -> Result<Self, CustodyError> {
        let observed = PathObservation::for_creation(database)?;
        let directory = database
            .parent()
            .ok_or(CustodyError::Path(PathError::InvalidPath))?;
        let permitted = lock_path_for(database)?;
        // Inspect before creating a permanent lock in an unfamiliar directory,
        // then recheck under custody in case a cooperating writer won the race.
        let check_directory = || {
            for entry in fs::read_dir(directory).map_err(|_| CustodyError::Unavailable)? {
                if entry.map_err(|_| CustodyError::Unavailable)?.path() != permitted {
                    return Err(CustodyError::Path(PathError::AlreadyExists));
                }
            }
            Ok(())
        };
        check_directory()?;
        let lease = Self(acquire(database, observed, false)?);
        lease.0.observed_path.revalidate()?;
        check_directory()?;
        Ok(lease)
    }

    pub(super) fn bind_exclusive_creation(&mut self) -> Result<(), CustodyError> {
        self.0.observed_path = self.0.observed_path.after_exclusive_creation()?;
        self.0.verify_identity()
    }

    pub fn try_acquire(database: &Path) -> Result<Self, CustodyError> {
        let observed = PathObservation::existing_identity_only(database)?;
        let lease = acquire(database, observed, false)?;
        let this = Self(lease);
        this.observe_recovery_requirement()?;
        Ok(this)
    }

    pub fn verify_identity(&self) -> Result<(), CustodyError> {
        self.0.verify_identity()
    }

    pub fn observe_recovery_requirement(&self) -> Result<RecoveryObservation, CustodyError> {
        self.0.verify_identity()?;
        match PathObservation::existing(&self.0.database_path) {
            Ok(_) => Ok(RecoveryObservation::NoRollbackJournalObserved),
            Err(PathError::RecoveryRequired) => Ok(RecoveryObservation::RollbackJournalRetained),
            Err(error) => Err(error.into()),
        }
    }
}

impl Lease {
    fn verify_identity(&self) -> Result<(), CustodyError> {
        self.observed_path.revalidate_identity()?;
        let path_meta =
            fs::symlink_metadata(&self.lock_path).map_err(|_| CustodyError::Unavailable)?;
        let file_meta = self
            .lock
            .file()
            .metadata()
            .map_err(|_| CustodyError::Unavailable)?;
        let path_identity = validated_lock(&path_meta, self.lock_identity.owner)?;
        let file_identity = validated_lock(&file_meta, self.lock_identity.owner)?;
        if path_identity != self.lock_identity || file_identity != self.lock_identity {
            return Err(CustodyError::LockIdentityChanged);
        }
        Ok(())
    }
}

fn acquire(
    database: &Path,
    observed_path: PathObservation,
    shared: bool,
) -> Result<Lease, CustodyError> {
    let parent = database
        .parent()
        .ok_or(CustodyError::Path(PathError::InvalidPath))?;
    let owner = fs::symlink_metadata(parent)
        .map_err(|_| CustodyError::Unavailable)?
        .uid();
    let lock_path = lock_path_for(database)?;
    let (file, identity) = open_lock(&lock_path, owner)?;
    let result = if shared {
        OwnershipLock::acquire_shared(file)
    } else {
        OwnershipLock::acquire(file)
    };
    let lock = match result {
        Ok(lock) => lock,
        Err(error) if error.kind() == std::io::ErrorKind::WouldBlock => {
            return Err(CustodyError::Busy);
        }
        Err(_) => return Err(CustodyError::Unavailable),
    };
    let lease = Lease {
        database_path: database.to_path_buf(),
        observed_path,
        lock_path,
        lock_identity: identity,
        lock,
    };
    lease.verify_identity()?;
    Ok(lease)
}

fn lock_path_for(database: &Path) -> Result<PathBuf, CustodyError> {
    let mut name = database
        .file_name()
        .ok_or(CustodyError::Path(PathError::InvalidPath))?
        .to_os_string();
    name.push(".auth-custody.lock");
    Ok(database.with_file_name(name))
}

fn open_lock(path: &Path, owner: u32) -> Result<(File, LockIdentity), CustodyError> {
    let expected = match fs::symlink_metadata(path) {
        Ok(metadata) => Some(validated_lock(&metadata, owner)?),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
        Err(_) => return Err(CustodyError::Unavailable),
    };
    let file = match expected {
        Some(_) => OpenOptions::new()
            .read(true)
            .write(true)
            .open(path)
            .map_err(|_| CustodyError::Unavailable)?,
        None => match OpenOptions::new()
            .read(true)
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(path)
        {
            Ok(file) => file,
            // A cooperating participant may have won creation. Never truncate
            // it; revalidate the existing inode before opening it normally.
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {
                let metadata = fs::symlink_metadata(path).map_err(|_| CustodyError::Unavailable)?;
                validated_lock(&metadata, owner)?;
                OpenOptions::new()
                    .read(true)
                    .write(true)
                    .open(path)
                    .map_err(|_| CustodyError::Unavailable)?
            }
            Err(_) => return Err(CustodyError::Unavailable),
        },
    };
    let path_metadata = fs::symlink_metadata(path).map_err(|_| CustodyError::Unavailable)?;
    let path_identity = validated_lock(&path_metadata, owner)?;
    let actual = validated_lock(
        &file.metadata().map_err(|_| CustodyError::Unavailable)?,
        owner,
    )?;
    if path_identity != actual
        || expected
            .as_ref()
            .is_some_and(|expected| expected != &actual)
    {
        return Err(CustodyError::LockIdentityChanged);
    }
    Ok((file, actual))
}

fn validated_lock(metadata: &fs::Metadata, owner: u32) -> Result<LockIdentity, CustodyError> {
    if !metadata.is_file()
        || metadata.file_type().is_symlink()
        || metadata.nlink() != 1
        || metadata.mode() & 0o7777 != 0o600
        || metadata.uid() != owner
        || metadata.len() != 0
    {
        return Err(CustodyError::InvalidLockFile);
    }
    Ok(LockIdentity {
        device: metadata.dev(),
        inode: metadata.ino(),
        owner: metadata.uid(),
        group: metadata.gid(),
        mode: metadata.mode(),
    })
}

#[cfg(test)]
mod tests;
