//! Isolated codec qualification. This does not export or activate the module in
//! the production library, AuthFlow, native app, or FFI.
use nexus_core::server::{CONTRACT_ID, REST_BASE_URL, auth};
mod pending_flow;
