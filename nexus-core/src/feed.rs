//! Independently authored, I/O-free Feed domain.
//!
//! `document` is the production wire-compatible domain for the current UI.
//! The normalized model re-exported here remains a separately tested prototype;
//! it is not used to import the application's existing documents.
//! The caller supplies stable identifiers, time and authenticated ownership.
//! Media are opaque references: this module never resolves or mutates a path.
//! Unknown snapshot fields survive reads and domain mutations. They do not grant
//! permissions or enable unimplemented features.

pub mod document;
mod model;
mod state;

pub use model::*;
pub use state::*;
