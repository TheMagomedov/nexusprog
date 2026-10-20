//! Independently authored Nexus domain primitives.
//!
//! This crate is intentionally not linked to the current iOS application.
//! It performs no I/O, networking, encryption, or platform calls.
//! See ../PROVENANCE.md for the scope and limits of independence claims.
#![forbid(unsafe_code)]

pub mod outbox;
