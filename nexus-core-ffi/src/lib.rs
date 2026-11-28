//! Small caller-buffer C boundary. All objects remain owned by Rust and are
//! addressed by monotonic integer handles. UI consumers use the document API.
//!
//! Invalid non-null C pointers cannot be validated by Rust. The documented
//! readable/writable extent and non-aliasing rules are caller obligations.
//! Panics never unwind across C; a poisoned registry fails closed. Allocation
//! failure and process termination cannot be recovered by catch_unwind.

mod document;
mod engine;
mod live_commands;
mod messaging;
mod messaging_draft;
mod native_history;
mod native_journal;
mod native_outbox;
mod server_auth;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
mod server_auth_storage;
mod server_durable_auth;
#[cfg(test)]
mod tests;

use std::panic::{AssertUnwindSafe, catch_unwind};

/// Submit exactly once, then copy and release the returned response. Zero means
/// the transport did not produce a response; an operation may have committed if
/// a panic happened during execution, so callers must reconcile before retrying.
///
/// # Safety
/// `request` must identify `length` readable initialized bytes for this call,
/// without concurrent modification. It may be null only for an empty request.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nexus_bridge_call(request: *const u8, length: usize) -> u64 {
    if length == 0 || length > engine::MAX_REQUEST_BYTES || request.is_null() {
        return 0;
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: extent/lifetime are the C caller's contract; length is bounded
        // below isize::MAX, and no borrowed input survives this synchronous call.
        let bytes = unsafe { std::slice::from_raw_parts(request, length) };
        engine::call(bytes)
    }))
    .unwrap_or(0)
}

/// The response's exact byte count, or zero for an unavailable/stale handle.
#[unsafe(no_mangle)]
pub extern "C" fn nexus_bridge_response_size(response: u64) -> usize {
    catch_unwind(|| engine::response_size(response)).unwrap_or(0)
}

/// Copy a response without consuming it. Returns 0 on success, 1 for a null
/// destination, 2 for a stale handle, 3 for insufficient capacity, 4 if poisoned.
///
/// # Safety
/// `destination` must identify `capacity` writable bytes for this call. It must
/// not overlap any concurrently accessed memory. The Rust-owned response bytes
/// are never exposed as a pointer, so the destination cannot alias them legally.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nexus_bridge_response_copy(
    response: u64,
    destination: *mut u8,
    capacity: usize,
) -> u32 {
    if destination.is_null() {
        return 1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        engine::with_response(response, |bytes| {
            if capacity < bytes.len() {
                return 3;
            }
            // SAFETY: destination extent and no concurrent access are caller
            // obligations; bytes stays borrowed under the registry lock.
            unsafe {
                std::ptr::copy_nonoverlapping(bytes.as_ptr(), destination, bytes.len());
            }
            0
        })
    }))
    .unwrap_or(4)
}

/// Release exactly one Rust-owned response; a duplicate/stale release returns 2.
/// Caller response storage is never allocated or freed by Rust.
#[unsafe(no_mangle)]
pub extern "C" fn nexus_bridge_response_release(response: u64) -> u32 {
    catch_unwind(|| engine::release(response)).unwrap_or(4)
}
