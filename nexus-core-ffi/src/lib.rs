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

#[cfg(test)]
mod abi_test_support {
    use super::{
        nexus_bridge_call, nexus_bridge_response_copy, nexus_bridge_response_release,
        nexus_bridge_response_size,
    };
    use serde_json::{Value, json};

    pub(super) fn call(command: Value) -> Value {
        let request = serde_json::to_vec(&json!({"version":1,"command":command})).unwrap();
        // SAFETY: request stays alive and immutable throughout the C call.
        let handle = unsafe { nexus_bridge_call(request.as_ptr(), request.len()) };
        assert_ne!(handle, 0);
        let count = nexus_bridge_response_size(handle);
        assert!((1..=32 * 1024).contains(&count));
        let mut buffer = vec![0; count];
        // SAFETY: the destination owns count writable bytes and cannot alias Rust's response.
        assert_eq!(
            unsafe { nexus_bridge_response_copy(handle, buffer.as_mut_ptr(), count) },
            0
        );
        assert_eq!(nexus_bridge_response_release(handle), 0);
        serde_json::from_slice(&buffer).unwrap()
    }
}

#[cfg(test)]
mod attachment_dispatch_abi {
    use super::abi_test_support::call;
    use serde_json::{Value, json};

    fn command(state: &Value, action: Value) -> Value {
        json!({"op":"rest_attachment_dispatch","intent":{"account":"account","chat":"chat","sender":"sender","client":"client",
           "resource_sha256":"a".repeat(64),"metadata_sha256":"b".repeat(64)},
           "previous":state,"token":"outbox-generation","action":action})
    }

    #[test]
    fn exported_bridge_fences_upload_and_commits_only_the_known_resource() {
        let run = |s: &Value, a: Value| {
            let response = call(command(s, a));
            assert_eq!(response["ok"], true, "{response}");
            response["result"].clone()
        };
        let staged = run(&Value::Null, json!({"kind":"stage"}));
        assert_eq!(staged["effect"], "none");
        let upload = run(&staged["state"], json!({"kind":"claim_upload","attempt":1}));
        assert_eq!(upload["effect"], "upload");
        assert_eq!(
            run(&upload["state"], json!({"kind":"claim_upload","attempt":1}))["effect"],
            "none"
        );
        let known = run(
            &upload["state"],
            json!({"kind":"uploaded","attempt":1,"url":"https://files.example/media/owned"}),
        );
        assert_eq!(known["phase"], "message_ready");
        let post = run(&known["state"], json!({"kind":"claim_message","attempt":2}));
        assert_eq!(post["effect"], "post_message");
        assert_eq!(post["url"], "https://files.example/media/owned");
        assert_eq!(
            run(&post["state"], json!({"kind":"reconcile","attempt":2}))["effect"],
            "lookup_message"
        );
        let confirmed = run(
            &post["state"],
            json!({"kind":"confirmed","attempt":2,"server":"verified-message"}),
        );
        assert_eq!(confirmed["phase"], "accepted");
        assert_eq!(confirmed["server"], "verified-message");
        for action in [
            json!({"kind":"claim_upload","attempt":1}),
            json!({"kind":"reconcile","attempt":2,"path":"/unowned"}),
            json!({"kind":"inspect","url":"https://unowned"}),
            json!({"kind":"post_message","path":"/messages/"}),
        ] {
            let response = call(command(&post["state"], action));
            assert_eq!(response["ok"], false);
            assert!(response.get("result").is_none());
        }
        let mut other = command(
            &post["state"],
            json!({"kind":"confirmed","attempt":2,"server":"foreign"}),
        );
        other["intent"]["account"] = json!("another");
        assert_eq!(
            call(other)["error"]["code"],
            "invalid_rest_attachment_transition"
        );
    }
}
