//! Independently authored Nexus domain primitives.
//!
//! This crate is intentionally not linked to the current iOS application.
//! Only `storage` performs explicit local file/database I/O. Feed domain logic
//! has no I/O. No module opens a network connection or the existing app's data.
//! See ../PROVENANCE.md for the scope and limits of independence claims.
#![forbid(unsafe_code)]

pub mod feed;
pub mod feed_repository;
pub mod limits;
pub mod outbox;
pub mod storage;
