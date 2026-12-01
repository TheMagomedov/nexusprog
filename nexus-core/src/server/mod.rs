//! Own server protocol and state machines. This module performs no I/O.
//!
//! Platform code executes returned requests and stores credentials in Keychain.
//! Offline QA data is never implicitly promoted into a server account.
//! The accepted contract is `nexus-native-backend-delta/1`; its auth success
//! schemas are open, so auth decoding deliberately supports explicit documented
//! branches only. Live fixture and client integration work is still required.

pub mod adoption;
pub mod auth;
pub mod durable_flow;
pub mod feed;
pub mod pending_flow;
pub mod profile;

pub const CONTRACT_ID: &str = "nexus-native-backend-delta/1";
pub const REST_BASE_URL: &str = "https://api.nexus-corp.ru/api";
pub const REALTIME_URL: &str = "wss://api.nexus-corp.ru/api/ws";
pub const CALL_SIGNALING_URL: &str = "wss://api.nexus-corp.ru/api/calls/signal";

#[cfg(test)]
mod tests;

#[cfg(test)]
mod profile_tests;
