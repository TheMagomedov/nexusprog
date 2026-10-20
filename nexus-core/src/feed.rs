//! Independently authored, I/O-free Feed domain.
//!
//! This is a new snapshot format, not a decoder for the current Swift store.
//! The caller supplies stable identifiers, time and authenticated ownership.
//! Media are opaque references: this module never resolves or mutates a path.
//! Unknown snapshot fields survive reads and domain mutations. They do not grant
//! permissions or enable unimplemented features.

mod model;
mod state;

pub use model::*;
pub use state::*;
