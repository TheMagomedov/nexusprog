//! Durable boundary for the independent feed, without importing the current UI.
//!
//! A mutation runs on a clone. Readers see it only after SQLite commits its
//! complete snapshot. Domain revisions and storage CAS revisions are distinct:
//! one transaction may perform several domain operations.

use crate::feed::{self, ActorId, FeedError, FeedState};
use crate::outbox;
use crate::storage::{self, SnapshotVersion, SqliteStore};

pub const SNAPSHOT_NAMESPACE: &str = "nexus.feed";

#[derive(Debug)]
pub enum Error {
    Storage(storage::Error),
    Domain(FeedError),
    InvalidStorageAccount(outbox::Error),
    RevisionNotAdvanced,
    MissingSnapshot,
    ReloadRequired,
}

impl From<storage::Error> for Error {
    fn from(value: storage::Error) -> Self {
        Self::Storage(value)
    }
}

impl From<FeedError> for Error {
    fn from(value: FeedError) -> Self {
        Self::Domain(value)
    }
}

pub type Result<T> = std::result::Result<T, Error>;

pub struct FeedRepository {
    store: SqliteStore,
    account: feed::AccountId,
    storage_account: outbox::AccountId,
    actor: ActorId,
    state: FeedState,
    persisted: Option<SnapshotVersion>,
    reload_required: bool,
}

impl FeedRepository {
    /// The store must point to a separate, Nexus-owned database. No import from
    /// the existing application's files is implicit in this constructor.
    pub fn open(store: SqliteStore, account: feed::AccountId, actor: ActorId) -> Result<Self> {
        let storage_account =
            outbox::AccountId::new(account.as_str()).map_err(Error::InvalidStorageAccount)?;
        let saved = store.snapshot(&storage_account, SNAPSHOT_NAMESPACE, feed::SNAPSHOT_VERSION)?;
        let (state, persisted) = match saved {
            Some(saved) => (
                FeedState::from_snapshot_json(&account, &actor, &saved.bytes)?,
                Some(saved.version),
            ),
            None => (FeedState::new(account.clone(), actor.clone()), None),
        };
        Ok(Self {
            store,
            account,
            storage_account,
            actor,
            state,
            persisted,
            reload_required: false,
        })
    }

    pub fn state(&self) -> &FeedState {
        &self.state
    }

    pub fn persisted_version(&self) -> Option<SnapshotVersion> {
        self.persisted
    }

    pub fn requires_reload(&self) -> bool {
        self.reload_required
    }

    /// A rejected operation never publishes its intermediate in-memory edits.
    /// A storage error blocks further writes until reload resolves disk state.
    pub fn transaction<T>(
        &mut self,
        mutate: impl FnOnce(&mut FeedState) -> std::result::Result<T, FeedError>,
    ) -> Result<T> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        let before = self.state.snapshot_json()?;
        let mut candidate = self.state.clone();
        let result = mutate(&mut candidate)?;
        let bytes = candidate.snapshot_json()?;
        // Also defends against replacing the entire candidate with another
        // account/actor or an invalid restored state inside the closure.
        let validated = FeedState::from_snapshot_json(&self.account, &self.actor, &bytes)?;
        if bytes == before {
            return Ok(result);
        }
        if validated.snapshot().revision <= self.state.snapshot().revision {
            return Err(Error::RevisionNotAdvanced);
        }
        self.commit(validated, &bytes)?;
        Ok(result)
    }

    /// Explicitly persist an empty initial feed without inventing a mutation.
    pub fn checkpoint(&mut self) -> Result<()> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        if self.persisted.is_some() {
            return Ok(());
        }
        let bytes = self.state.snapshot_json()?;
        self.commit(self.state.clone(), &bytes)
    }

    fn commit(&mut self, candidate: FeedState, bytes: &[u8]) -> Result<()> {
        let version = match self.store.compare_and_swap_snapshot(
            &self.storage_account,
            SNAPSHOT_NAMESPACE,
            self.persisted,
            feed::SNAPSHOT_VERSION,
            bytes,
        ) {
            Ok(version) => version,
            Err(error) => {
                // Even an uncertain I/O error cannot justify publishing the
                // candidate or blindly retrying against an assumed disk state.
                self.reload_required = true;
                return Err(Error::Storage(error));
            }
        };
        self.persisted = Some(version);
        self.state = candidate;
        Ok(())
    }

    pub fn reload(&mut self) -> Result<()> {
        // A failed explicit refresh must also fence writes. Keeping an old
        // projection writable could overwrite a corrupted payload whose CAS
        // revision was not advanced by the source of corruption.
        self.reload_required = true;
        let saved = self.store.snapshot(
            &self.storage_account,
            SNAPSHOT_NAMESPACE,
            feed::SNAPSHOT_VERSION,
        )?;
        let (state, persisted) = match saved {
            Some(saved) => (
                FeedState::from_snapshot_json(&self.account, &self.actor, &saved.bytes)?,
                Some(saved.version),
            ),
            None if self.persisted.is_none() => (
                FeedState::new(self.account.clone(), self.actor.clone()),
                None,
            ),
            None => return Err(Error::MissingSnapshot),
        };
        self.state = state;
        self.persisted = persisted;
        self.reload_required = false;
        Ok(())
    }

    /// Transfer the same locked store when switching to another account.
    pub fn into_store(self) -> SqliteStore {
        self.store
    }
}
