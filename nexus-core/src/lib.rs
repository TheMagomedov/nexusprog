//! Independently authored Nexus domain primitives.
//!
//! Production Feed uses this crate through the bounded C ABI. Other modules
//! are foundations and are not a completed replacement for native messaging.
//! Only storage modules perform explicit local file/database I/O. Domain logic
//! has no I/O or ambient clock. No module opens a network connection.
//! See ../PROVENANCE.md for the scope and limits of independence claims.
#![forbid(unsafe_code)]

pub mod feed;
pub mod feed_repository;
pub mod limits;
pub mod messaging;
pub mod outbox;
pub mod server;
pub mod storage;
