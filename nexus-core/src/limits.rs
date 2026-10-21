//! Shared envelope limits for domain snapshots and durable storage.
//!
//! This bounds encoded bytes, not a product quota on posts or media. Migration
//! adapters must measure their final encoded output before switching stores.

pub const MAX_SNAPSHOT_BYTES: usize = 64 * 1024 * 1024;
