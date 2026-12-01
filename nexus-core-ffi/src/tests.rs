use crate::engine::*;
use nexus_core::feed::{AccountId, ActorId, PostContent, PostDraft, PostId};
use nexus_core::feed_repository::FeedRepository;
use nexus_core::storage::SqliteStore;
use serde_json::{Value, json};
use std::fs;
use std::path::PathBuf;
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};

// The ABI deliberately shares one bounded process-wide session registry. Keep
// independent fixtures from exhausting its production limit in parallel tests.
static TEST_REGISTRY: Mutex<()> = Mutex::new(());

#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn auth_storage_owner() -> Vec<u8> {
    static NEXT: AtomicU64 = AtomicU64::new(1);
    let mut owner = vec![91u8; 8];
    owner.extend_from_slice(&NEXT.fetch_add(1, Ordering::Relaxed).to_be_bytes());
    owner
}

#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn auth_storage_fixture() -> (Fixture, PathBuf) {
    let fixture = Fixture::new();
    assert!(
        std::process::Command::new("/bin/chmod")
            .arg("700")
            .arg(&fixture.0)
            .status()
            .unwrap()
            .success()
    );
    let path = fs::canonicalize(&fixture.0).unwrap().join("auth.sqlite");
    (fixture, path)
}

#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn auth_storage_call(session: u64, action: Value) -> Value {
    invoke(json!({"op":"server_auth_storage_call","session":session,"action":action}))
}

#[test]
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn new_installation_reservation_cannot_create_sql_or_impersonate_a_catalog_session() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let (_fixture, path) = auth_storage_fixture();
    let owner = auth_storage_owner();
    let reserve = json!({"op":"server_auth_storage_reserve_installation", "owner":owner, "path":path, "instance":vec![77;32]});
    let opened = invoke(reserve.clone());
    assert_eq!(opened["result"]["capability"], "installation_reservation");
    let session = opened["result"]["session"].as_u64().unwrap();
    assert_eq!(invoke(reserve.clone()), opened);
    let lookup = json!({"op":"server_auth_storage_lookup","owner":owner,"path":path,"instance":vec![77;32],"mode":"reserve_installation"});
    assert_eq!(invoke(lookup.clone()), opened);
    let mut wrong_kind = lookup.clone();
    wrong_kind["mode"] = json!("create");
    assert_eq!(
        invoke(wrong_kind)["error"]["code"],
        "auth_storage_owner_binding_mismatch"
    );
    assert_eq!(
        auth_storage_call(
            session,
            json!({"action":"prepare_catalog","operation_id":vec![88;16]})
        )["error"]["code"],
        "auth_storage_reservation_only"
    );
    let create = |owner| json!({"op":"server_auth_storage_create","owner":owner,"path":path,"instance":vec![77;32]});
    assert_eq!(
        invoke(create(auth_storage_owner()))["error"]["code"],
        "auth_storage_busy"
    );
    assert!(!path.exists());
    assert_eq!(
        invoke(json!({"op":"server_auth_storage_close","session":session}))["ok"],
        true
    );
    assert_eq!(invoke(lookup)["result"]["owner_state"], "closed");
    let database = invoke(create(auth_storage_owner()))["result"]["session"]
        .as_u64()
        .unwrap();
    assert_eq!(
        invoke(json!({"op":"server_auth_storage_close","session":database}))["ok"],
        true
    );
    let before = fs::read(&path).unwrap();
    let mut next = reserve;
    next["owner"] = json!(auth_storage_owner());
    assert_eq!(
        invoke(next)["error"]["code"],
        "auth_storage_unsafe_or_unavailable_path"
    );
    assert_eq!(fs::read(&path).unwrap(), before);
}

#[test]
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn auth_storage_catalog_exact_readback_is_catalog_only_and_restart_is_idempotent() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let (_fixture, path) = auth_storage_fixture();
    let opened = invoke(
        json!({"op":"server_auth_storage_create","path":path,"instance":vec![71;32],"owner":auth_storage_owner()}),
    );
    assert_eq!(opened["ok"], true, "{opened}");
    let session = opened["result"]["session"].as_u64().unwrap();
    assert_eq!(opened["result"]["capability"], "catalog_only");
    let prepared = auth_storage_call(
        session,
        json!({"action":"prepare_catalog","operation_id":vec![72;16]}),
    );
    assert_eq!(prepared["ok"], true, "{prepared}");
    let effect = &prepared["result"]["effect"];
    assert_eq!(effect["kind"], "immutable_put");
    let committed = auth_storage_call(
        session,
        json!({"action":"object_readback","effect_id":effect["effect_id"],"actual_selector":effect["reference"]["selector"],"bytes":effect["bytes"]}),
    );
    assert_eq!(committed["ok"], true, "{committed}");
    let publication = committed["result"]["publication"].clone();
    assert_eq!(publication["account_ready"], false);
    assert_eq!(publication["kind"], "catalog_committed");
    assert_eq!(publication["commit_sequence"], 1);
    let current = auth_storage_call(session, json!({"action":"current_catalog_reference"}));
    let value = &current["result"]["value"];
    let absent = auth_storage_call(
        session,
        json!({"action":"selected_credential_reference","head":value["head"],
        "actual_selector":value["reference"]["selector"],"bytes":effect["bytes"],"revision":0,"switch_generation":0,
        "account":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"}),
    );
    assert_eq!(absent["error"]["code"], "auth_storage_binding_mismatch");
    assert!(absent.get("result").is_none());
    let forged = auth_storage_call(
        session,
        json!({"action":"selected_credential_readback","read_id":1,
        "actual_selector":"authobj-v1:unknown","bytes":[0]}),
    );
    assert_eq!(forged["error"]["code"], "auth_storage_stale_effect");
    assert!(forged.get("result").is_none());
    let receipt = auth_storage_call(
        session,
        json!({"action":"catalog_receipt","receipt_handle":publication["receipt_handle"]}),
    );
    assert_eq!(receipt["result"]["publication"], publication);
    assert_eq!(
        invoke(json!({"op":"server_auth_storage_close","session":session}))["ok"],
        true
    );
    assert_eq!(
        auth_storage_call(session, json!({"action":"effect"}))["error"]["code"],
        "session_closed"
    );
    let reopened = invoke(
        json!({"op":"server_auth_storage_open","path":path,"instance":vec![71;32],"owner":auth_storage_owner()}),
    );
    let fresh = reopened["result"]["session"].as_u64().unwrap();
    assert_ne!(fresh, session);
    let read = auth_storage_call(fresh, json!({"action":"recover_catalog"}));
    let read = &read["result"]["effect"];
    assert_eq!(read["kind"], "immutable_read");
    assert_eq!(read["bytes"], Value::Null);
    let recovered = auth_storage_call(
        fresh,
        json!({"action":"object_readback","effect_id":read["effect_id"],"actual_selector":effect["reference"]["selector"],"bytes":effect["bytes"]}),
    );
    assert_eq!(recovered["result"]["publication"]["commit_sequence"], 1);
    assert_eq!(recovered["result"]["publication"]["account_ready"], false);
    assert_eq!(
        invoke(json!({"op":"server_auth_storage_close","session":fresh}))["ok"],
        true
    );
}

#[test]
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn auth_storage_rejects_wrong_stale_missing_and_caller_forged_receipt_fields() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let (_fixture, path) = auth_storage_fixture();
    let opened = invoke(
        json!({"op":"server_auth_storage_create","path":path,"instance":vec![71;32],"owner":auth_storage_owner()}),
    );
    let session = opened["result"]["session"].as_u64().unwrap();
    let prepared = auth_storage_call(
        session,
        json!({"action":"prepare_catalog","operation_id":vec![72;16]}),
    );
    let effect = &prepared["result"]["effect"];
    for bytes in [Value::Null, json!([1, 2, 3])] {
        assert_eq!(
            auth_storage_call(
                session,
                json!({"action":"object_readback","effect_id":effect["effect_id"],"actual_selector":effect["reference"]["selector"],"bytes":bytes})
            )["ok"],
            false
        );
    }
    assert_eq!(
        auth_storage_call(
            session,
            json!({"action":"object_readback","effect_id":effect["effect_id"],"actual_selector":"wrong","bytes":effect["bytes"]})
        )["error"]["code"],
        "auth_storage_binding_mismatch"
    );
    assert_eq!(
        auth_storage_call(
            session,
            json!({"action":"object_readback","effect_id":effect["effect_id"],"actual_selector":effect["reference"]["selector"]})
        )["ok"],
        false
    );
    assert_eq!(
        auth_storage_call(
            session,
            json!({"action":"object_readback","effect_id":effect["effect_id"],"actual_selector":effect["reference"]["selector"],"bytes":effect["bytes"],"receipt":{"committed":true}})
        )["ok"],
        false
    );
    let read = auth_storage_call(
        session,
        json!({"action":"request_read","effect_id":effect["effect_id"]}),
    );
    let current = &read["result"]["effect"];
    assert_eq!(
        auth_storage_call(
            session,
            json!({"action":"object_readback","effect_id":effect["effect_id"],"actual_selector":effect["reference"]["selector"],"bytes":effect["bytes"]})
        )["error"]["code"],
        "auth_storage_stale_effect"
    );
    assert_eq!(
        auth_storage_call(
            session,
            json!({"action":"object_readback","effect_id":current["effect_id"],"actual_selector":effect["reference"]["selector"],"bytes":effect["bytes"]})
        )["ok"],
        true
    );
    assert_eq!(
        auth_storage_call(session, json!({"action":"authenticate","receipt_handle":1}))["ok"],
        false
    );
    assert_eq!(
        invoke(json!({"op":"server_auth_storage_close","session":session}))["ok"],
        true
    );
}

#[test]
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn auth_storage_busy_and_restart_keep_pending_immutable_operation() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let (_fixture, path) = auth_storage_fixture();
    let opened = invoke(
        json!({"op":"server_auth_storage_create","path":path,"instance":vec![71;32],"owner":auth_storage_owner()}),
    );
    let session = opened["result"]["session"].as_u64().unwrap();
    assert_eq!(
        invoke(
            json!({"op":"server_auth_storage_open","path":path,"instance":vec![71;32],"owner":auth_storage_owner()})
        )["error"]["code"],
        "auth_storage_busy"
    );
    let prepared = auth_storage_call(
        session,
        json!({"action":"prepare_catalog","operation_id":vec![72;16]}),
    );
    let put = prepared["result"]["effect"].clone();
    assert_eq!(
        invoke(json!({"op":"server_auth_storage_close","session":session}))["ok"],
        true
    );
    let fresh = invoke(json!({"op":"server_auth_storage_open","path":path,"instance":vec![71;32],"owner":auth_storage_owner()}))
        ["result"]["session"]
        .as_u64()
        .unwrap();
    let read =
        auth_storage_call(fresh, json!({"action":"recover_catalog"}))["result"]["effect"].clone();
    assert_eq!(read["reference"], put["reference"]);
    assert_eq!(
        auth_storage_call(
            fresh,
            json!({"action":"object_readback","effect_id":read["effect_id"],"actual_selector":read["reference"]["selector"],"bytes":null})
        )["error"]["code"],
        "auth_storage_object_unavailable"
    );
    let retry = auth_storage_call(
        fresh,
        json!({"action":"retry_put","effect_id":read["effect_id"]}),
    )["result"]["effect"]
        .clone();
    assert_eq!(retry["bytes"], put["bytes"]);
    assert_eq!(
        auth_storage_call(
            fresh,
            json!({"action":"object_readback","effect_id":retry["effect_id"],"actual_selector":retry["reference"]["selector"],"bytes":retry["bytes"]})
        )["ok"],
        true
    );
    assert_eq!(
        invoke(json!({"op":"server_auth_storage_close","session":fresh}))["ok"],
        true
    );
}

#[test]
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn auth_storage_journal_failure_preserves_all_bytes_before_opening_sqlite() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let (_fixture, path) = auth_storage_fixture();
    let opened = invoke(
        json!({"op":"server_auth_storage_create","path":path,"instance":vec![71;32],"owner":auth_storage_owner()}),
    );
    let session = opened["result"]["session"].as_u64().unwrap();
    assert_eq!(
        invoke(json!({"op":"server_auth_storage_close","session":session}))["ok"],
        true
    );
    let before = fs::read(&path).unwrap();
    let journal = path.with_file_name("auth.sqlite-journal");
    fs::write(&journal, b"unresolved journal").unwrap();
    assert!(
        std::process::Command::new("/bin/chmod")
            .arg("600")
            .arg(&journal)
            .status()
            .unwrap()
            .success()
    );
    assert_eq!(
        invoke(
            json!({"op":"server_auth_storage_open","path":path,"instance":vec![71;32],"owner":auth_storage_owner()})
        )["error"]["code"],
        "auth_storage_recovery_required"
    );
    assert_eq!(fs::read(&path).unwrap(), before);
    assert_eq!(fs::read(journal).unwrap(), b"unresolved journal");
}

#[test]
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn auth_storage_open_reply_loss_lookup_and_exact_owner_binding() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let (_fixture, path) = auth_storage_fixture();
    let owner = auth_storage_owner();
    let create =
        json!({"op":"server_auth_storage_create","owner":owner,"path":path,"instance":vec![71;32]});
    let reply = call(&serde_json::to_vec(&json!({"version":1,"command":create})).unwrap());
    assert_ne!(reply, 0);
    // Simulate a client that lost the response after C completed the open.
    assert_eq!(release(reply), 0);
    let lookup = json!({"op":"server_auth_storage_lookup","owner":owner,"path":path,"instance":vec![71;32],"mode":"create"});
    let found = invoke(lookup.clone());
    assert_eq!(found["result"]["owner_state"], "live");
    let session = found["result"]["session"].as_u64().unwrap();
    assert_eq!(invoke(create.clone()), found);
    for (field, value) in [
        ("path", json!(path.with_file_name("other.sqlite"))),
        ("instance", json!(vec![72; 32])),
        ("op", json!("server_auth_storage_open")),
    ] {
        let mut changed = create.clone();
        changed[field] = value;
        assert_eq!(
            invoke(changed)["error"]["code"],
            "auth_storage_owner_binding_mismatch"
        );
    }
    for (field, value) in [
        ("path", json!(path.with_file_name("other.sqlite"))),
        ("instance", json!(vec![72; 32])),
        ("mode", json!("existing")),
    ] {
        let mut changed = lookup.clone();
        changed[field] = value;
        assert_eq!(
            invoke(changed)["error"]["code"],
            "auth_storage_owner_binding_mismatch"
        );
    }
    assert_eq!(invoke(lookup.clone()), found);
    assert_eq!(
        invoke(json!({"op":"server_auth_storage_close","session":session}))["ok"],
        true
    );
    let before = fs::read(&path).unwrap();
    assert_eq!(invoke(create)["error"]["code"], "auth_storage_owner_closed");
    let closed = invoke(lookup);
    assert_eq!(closed["result"]["owner_state"], "closed");
    assert_eq!(closed["result"]["session"], Value::Null);
    assert_eq!(fs::read(path).unwrap(), before);
}

#[test]
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
fn auth_storage_owner_registry_is_bounded_and_never_evicts_failure_tombstones() {
    use crate::server_auth_storage::{Command, OpenKind, StorageRegistry, execute};
    let (_fixture, path) = auth_storage_fixture();
    let mut registry = StorageRegistry::default();
    let owner = [1; 16];
    for index in 1u8..=64 {
        let command = Command::Open {
            path: path.to_str().unwrap().into(),
            instance: [71; 32],
            owner: [index; 16],
        };
        assert!(execute(command, &mut registry, u64::from(index)).is_err());
    }
    assert_eq!(registry.live_count(), 0);
    let command = Command::Open {
        path: path.to_str().unwrap().into(),
        instance: [71; 32],
        owner: [65; 16],
    };
    assert_eq!(
        execute(command, &mut registry, 65).err().unwrap().code,
        "auth_storage_owner_capacity"
    );
    let found = execute(
        Command::Lookup {
            owner,
            path: path.to_str().unwrap().into(),
            instance: [71; 32],
            mode: OpenKind::Existing,
        },
        &mut registry,
        66,
    )
    .ok()
    .unwrap();
    assert_eq!(found["owner_state"], "failed");
    assert!(
        found["failure_code"]
            .as_str()
            .unwrap()
            .starts_with("auth_storage_")
    );
    let retry = Command::Open {
        path: path.to_str().unwrap().into(),
        instance: [71; 32],
        owner,
    };
    assert_eq!(
        execute(retry, &mut registry, 67).err().unwrap().code,
        "auth_storage_owner_failed"
    );
    let rebound = Command::Create {
        path: path.to_str().unwrap().into(),
        instance: [71; 32],
        owner,
    };
    assert_eq!(
        execute(rebound, &mut registry, 68).err().unwrap().code,
        "auth_storage_owner_binding_mismatch"
    );
    assert!(!path.exists());
}

fn invoke_bytes(request: &[u8]) -> Value {
    let response = call(request);
    assert_ne!(response, 0);
    let mut bytes = Vec::new();
    assert_eq!(
        with_response(response, |value| {
            bytes.extend_from_slice(value);
            0
        }),
        0
    );
    assert_eq!(response_size(response), bytes.len());
    assert_eq!(release(response), 0);
    assert_eq!(release(response), 2);
    assert_eq!(response_size(response), 0);
    serde_json::from_slice(&bytes).unwrap()
}
fn invoke(command: Value) -> Value {
    invoke_bytes(&serde_json::to_vec(&json!({"version": 1, "command": command})).unwrap())
}
#[test]
fn forward_journal_cancellation_keeps_the_claimed_operation_through_the_exported_abi() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let account = "10000000-0000-4000-8000-000000000001";
    let post = "20000000-0000-4000-8000-000000000001";
    let batch = "30000000-0000-4000-8000-000000000001";
    let attempt = "40000000-0000-4000-8000-000000000001";
    let targets: Vec<_> = (1..=2).map(|n| json!({"operation":format!("feed:50000000-0000-4000-8000-{n:012x}"),
        "account":account,"post":post,"change":{"kind":"forward","chat":format!("60000000-0000-4000-8000-{n:012x}"),
        "client":format!("70000000-0000-4000-8000-{n:012x}"),"source":{"kind":"feed_post","expected_revision":"1"}}})).collect();
    let run = |action| {
        crate::abi_test_support::call(
            json!({"op":"feed_forward_journal","path":fixture.database(),"account":account,"action":action}),
        )
    };
    let staged = run(json!({"op":"stage","batch":batch,"intents":targets}));
    assert_eq!(staged["ok"], true);
    let rows = &staged["result"]["rows"];
    let claim = |row: &Value| json!({"op":"advance","batch":batch,"operation":row["operation"],"expected_state":row["state"],"activity":{"kind":"claim","attempt":attempt}});
    let held = run(claim(&rows[0]));
    assert_eq!(held["result"]["effect"]["kind"], "post_forward");
    let cancelled = run(json!({"op":"cancel_ready","batch":batch}));
    let after = &cancelled["result"]["batch"]["rows"];
    assert_eq!(after[0]["outcome"], Value::Null);
    assert_eq!(after[1]["outcome"], json!({"kind":"cancelled"}));
    assert_eq!(run(claim(&after[1]))["error"]["code"], "stale_feed_forward");
    assert_eq!(run(claim(&after[0]))["result"]["effect"]["kind"], "lookup");
    let pending = run(json!({"op":"pending","limit":100}));
    assert_eq!(pending["result"]["rows"].as_array().unwrap().len(), 1);
    assert_eq!(
        run(json!({"op":"acknowledge","batch":batch}))["error"]["code"],
        "stale_feed_forward"
    );
}

fn invoke_draft(session: u64, scope: Value, command: Value) -> Value {
    invoke(
        json!({"op":"messaging_draft_execute","session":session,"scope":scope,"command_json":command.to_string()}),
    )
}

const AUTH_FIXTURE_ACCOUNT: &str = "7ffb69b0-5f36-4a13-b71f-3ab1247890ef";

fn durable_open(nonce: u8) -> u64 {
    let result = invoke(
        json!({"op":"server_auth_durable_open","flow_id":vec![80;16],
        "nonce":vec![nonce;16],"generation":7,"boot_id":vec![9;16],"now_ms":0}),
    );
    assert_eq!(result["ok"], true);
    assert_eq!(result["result"]["failure"], Value::Null);
    result["result"]["session"].as_u64().unwrap()
}
fn durable_call(session: u64, action: Value) -> Value {
    let result = invoke(json!({"op":"server_auth_durable_call","session":session,"action":action}));
    assert_eq!(result["ok"], true);
    result["result"].clone()
}
fn durable_ack(session: u64, write: &Value) -> Value {
    durable_call(
        session,
        json!({"action":"pending_readback_committed","writer":write["writer"],
        "write_id":write["write_id"],"committed_bytes":write["bytes"]}),
    )
}
fn durable_close(session: u64) {
    assert_eq!(
        invoke(json!({"op":"server_auth_durable_close","session":session}))["ok"],
        true
    );
}
fn durable_ready_code(nonce: u8) -> u64 {
    let session = durable_open(nonce);
    let sent = durable_call(
        session,
        json!({"action":"send_code","email":"fixture@example.invalid","mode":"sign_in","now_ms":1}),
    );
    assert_eq!(sent["effect"]["kind"], "persist_pending");
    let request = durable_ack(session, &sent["effect"]["write"]);
    let reply = durable_call(
        session,
        auth_response(request["effect"]["ticket"].clone(), 2, json!({"ttl":300})),
    );
    assert_eq!(
        durable_ack(session, &reply["effect"]["write"])["effect"]["kind"],
        "awaiting_code"
    );
    session
}
fn durable_accepted_tokens(nonce: u8) -> (u64, Value) {
    let session = durable_ready_code(nonce);
    let verified = durable_call(
        session,
        json!({"action":"verify_code","code":"001234","now_ms":3}),
    );
    let request = durable_ack(session, &verified["effect"]["write"]);
    let body: Vec<u8> = serde_json::from_value(request["effect"]["body"].clone()).unwrap();
    assert_eq!(
        serde_json::from_slice::<Value>(&body).unwrap()["code"],
        "001234"
    );
    let accepted = durable_call(
        session,
        auth_response(
            request["effect"]["ticket"].clone(),
            4,
            json!({"is_new":false,"access_token":"pending-access-fixture","refresh_token":"pending-refresh-fixture"}),
        ),
    );
    (session, accepted["effect"]["write"].clone())
}
fn durable_restore(write: &Value, nonce: u8) -> Value {
    invoke(json!({"op":"server_auth_durable_restore","flow_id":write["flow_id"],"expected_revision":write["revision"],
        "vault_bytes":write["bytes"],"nonce":vec![nonce;16],"generation":8,"boot_id":vec![9;16],"now_ms":5}))["result"].clone()
}

#[test]
fn durable_auth_abi_requires_real_readback_and_separate_adoption_without_commit_bypass() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let (session, accepted) = durable_accepted_tokens(31);
    assert_eq!(accepted["server"], nexus_core::server::REST_BASE_URL);
    assert_eq!(accepted["contract"], nexus_core::server::CONTRACT_ID);
    assert_eq!(accepted["namespace"], "chat.nexus.pending-auth.v1");
    assert_eq!(accepted["terminal_cancelled"], false);
    assert_eq!(
        durable_call(session, json!({"action":"retry_current_user","now_ms":5}))["failure"]["code"],
        "busy"
    );
    let read = durable_ack(session, &accepted);
    assert_eq!(read["effect"]["kind"], "request");
    assert_eq!(read["effect"]["path"], "/users/me");
    assert_eq!(
        durable_ack(session, &accepted)["failure"]["code"],
        "already_consumed"
    );
    let identity = durable_call(
        session,
        auth_response(
            read["effect"]["ticket"].clone(),
            6,
            json!({"id":AUTH_FIXTURE_ACCOUNT,"display_name":"Fixture Name","email":null}),
        ),
    );
    assert_eq!(identity["effect"]["kind"], "persist_pending");
    let adoption = durable_ack(session, &identity["effect"]["write"]);
    assert_eq!(adoption["state"]["stage"], "adoption_required");
    assert_eq!(adoption["effect"]["account_id"], AUTH_FIXTURE_ACCOUNT);
    assert!(!adoption.to_string().contains("pending-access-fixture"));
    assert!(!adoption.to_string().contains("pending-refresh-fixture"));
    let profile = durable_call(
        session,
        json!({"action":"profile_capture","credentials_ticket":adoption["effect"]["credentials_ticket"]}),
    );
    assert_eq!(profile["effect"]["availability"], "available");
    assert_eq!(profile["effect"]["profile"]["email"]["presence"], "null");
    assert_eq!(
        profile["effect"]["profile"]["username"]["presence"],
        "missing"
    );
    let bypass = invoke(json!({"op":"server_auth_durable_call","session":session,
        "action":{"action":"credentials_committed","ticket":adoption["effect"]["credentials_ticket"],"revision":1,"committed_bytes":[]}}));
    assert_eq!(bypass["error"]["code"], "invalid_request");
    assert_eq!(
        durable_call(
            session,
            json!({"action":"send_code","email":"other@example.invalid","mode":"sign_in","now_ms":7})
        )["failure"]["code"],
        "adoption_required"
    );
    durable_close(session);
}

#[test]
fn durable_auth_abi_exact_write_identity_unknown_latch_and_cross_handle_isolation() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let a = durable_open(32);
    let b = durable_open(33);
    let action =
        json!({"action":"send_code","email":"fixture@example.invalid","mode":"sign_in","now_ms":1});
    let aw = durable_call(a, action.clone())["effect"]["write"].clone();
    let bw = durable_call(b, action)["effect"]["write"].clone();
    assert_ne!(aw["write_id"], bw["write_id"]);
    assert_eq!(durable_ack(a, &bw)["failure"]["code"], "stale_receipt");
    let forged = json!({"action":"pending_readback_committed","writer":aw["writer"],"write_id":aw["write_id"],"committed_bytes":bw["bytes"]});
    assert_eq!(
        durable_call(a, forged)["failure"]["code"],
        "pending_binding_mismatch"
    );
    for outcome in ["outcome_unknown", "definitely_not_written"] {
        durable_call(
            a,
            json!({"action":"pending_write_failed","writer":aw["writer"],"write_id":aw["write_id"],"outcome":outcome}),
        );
    }
    let retry = durable_call(a, json!({"action":"retry_pending_write"}));
    assert_eq!(retry["state"]["pending_write_failure"], "outcome_unknown");
    assert_eq!(retry["effect"]["write"], aw);
    assert_eq!(durable_ack(a, &aw)["effect"]["kind"], "request");
    let legacy =
        invoke(json!({"op":"server_auth_flow_call","session":a,"action":{"action":"read"}}));
    assert_eq!(legacy["error"]["code"], "session_closed");
    assert_eq!(
        invoke(json!({"op":"server_auth_flow_close","session":a}))["error"]["code"],
        "session_closed"
    );
    assert_eq!(
        durable_call(a, json!({"action":"read"}))["state"]["stage"],
        "request_in_flight"
    );
    durable_close(a);
    durable_close(b);
}

#[test]
fn durable_auth_abi_safe_restore_claim_and_marker_recovery_never_replay_otp() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let (session, accepted) = durable_accepted_tokens(34);
    let restored = durable_restore(&accepted, 35);
    let restored_session = restored["session"].as_u64().unwrap();
    assert_eq!(restored["effect"]["kind"], "persist_pending");
    let claim = &restored["effect"]["write"];
    assert_eq!(claim["expected_revision"], accepted["revision"]);
    assert_ne!(claim["writer"]["owner"], accepted["writer"]["owner"]);
    assert_eq!(
        durable_ack(restored_session, claim)["effect"]["resume"]["stage"],
        "read_identity"
    );
    let get = durable_call(
        restored_session,
        json!({"action":"retry_current_user","now_ms":6}),
    );
    assert_eq!(
        durable_ack(restored_session, &get["effect"]["write"])["effect"]["bearer"],
        "pending-access-fixture"
    );
    durable_close(session);
    durable_close(restored_session);

    let session = durable_ready_code(36);
    let marker = durable_call(
        session,
        json!({"action":"verify_code","code":"001234","now_ms":3}),
    )["effect"]["write"]
        .clone();
    let bytes: Vec<u8> = serde_json::from_value(marker["bytes"].clone()).unwrap();
    assert!(!String::from_utf8(bytes).unwrap().contains("001234"));
    let recovery = durable_restore(&marker, 37);
    let recovered_session = recovery["session"].as_u64().unwrap();
    assert_eq!(recovery["effect"]["kind"], "recovery_only");
    assert_eq!(recovery["effect"]["reason"], "unknown_verification");
    assert_eq!(
        durable_call(
            recovered_session,
            json!({"action":"verify_code","code":"001234","now_ms":6})
        )["failure"]["code"],
        "recovery_only"
    );
    assert_eq!(
        durable_call(recovered_session, json!({"action":"pending_write"}))["effect"],
        Value::Null
    );
    durable_close(session);
    durable_close(recovered_session);
}

#[test]
fn durable_auth_abi_cancellation_settles_old_write_and_never_releases_held_http() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let session = durable_open(38);
    let marker = durable_call(
        session,
        json!({"action":"send_code","email":"fixture@example.invalid","mode":"sign_in","now_ms":1}),
    )["effect"]["write"]
        .clone();
    let cancel = durable_call(session, json!({"action":"request_cancel","now_ms":2}));
    assert_eq!(cancel["effect"]["kind"], "settlement_required");
    assert_eq!(cancel["effect"]["write"], marker);
    let tombstone = durable_ack(session, &marker);
    assert_eq!(tombstone["effect"]["kind"], "persist_pending");
    assert_eq!(tombstone["effect"]["write"]["terminal_cancelled"], true);
    assert_eq!(
        tombstone["effect"]["write"]["expected_revision"],
        marker["revision"]
    );
    assert_eq!(
        durable_ack(session, &tombstone["effect"]["write"])["effect"]["kind"],
        "cancelled"
    );
    assert_eq!(
        durable_call(
            session,
            json!({"action":"send_code","email":"fixture@example.invalid","mode":"sign_in","now_ms":3})
        )["failure"]["code"],
        "cancelled"
    );
    let restore = durable_restore(&tombstone["effect"]["write"], 39);
    assert_eq!(restore["effect"]["kind"], "cancelled");
    durable_close(restore["session"].as_u64().unwrap());
    durable_close(session);
    let empty = durable_open(40);
    let tombstone =
        durable_call(empty, json!({"action":"request_cancel","now_ms":1}))["effect"]["write"]
            .clone();
    assert_eq!(tombstone["expected_revision"], 0);
    assert_eq!(tombstone["revision"], 1);
    assert_eq!(tombstone["terminal_cancelled"], true);
    assert_eq!(
        durable_ack(empty, &tombstone)["effect"]["kind"],
        "cancelled"
    );
    durable_close(empty);
}

#[test]
fn durable_auth_abi_strict_shapes_and_bound_restore_fail_without_consuming_state() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let (session, accepted) = durable_accepted_tokens(41);
    for action in [
        json!({"action":"verify_code","code":1234,"now_ms":5}),
        json!({"action":"pending_readback_committed","writer":accepted["writer"],"write_id":accepted["write_id"]}),
        json!({"action":"read","extra":"credential-must-not-echo"}),
    ] {
        let rejected =
            invoke(json!({"op":"server_auth_durable_call","session":session,"action":action}));
        assert_eq!(rejected["error"]["code"], "invalid_request");
        assert!(!rejected.to_string().contains("credential-must-not-echo"));
    }
    assert_eq!(
        durable_call(session, json!({"action":"pending_write"}))["effect"]["write"],
        accepted
    );
    let mut wrong = accepted.clone();
    wrong["flow_id"] = json!(vec![81; 16]);
    assert_eq!(
        durable_restore(&wrong, 42)["failure"]["code"],
        "pending_binding_mismatch"
    );
    wrong = accepted.clone();
    wrong["revision"] = json!(999);
    assert_eq!(
        durable_restore(&wrong, 42)["failure"]["code"],
        "pending_revision_mismatch"
    );
    wrong = accepted.clone();
    wrong["bytes"] = json!([255]);
    assert_eq!(
        durable_restore(&wrong, 42)["failure"]["code"],
        "pending_corrupt"
    );
    wrong["bytes"] = json!(vec![0; 128 * 1024 + 1]);
    assert_eq!(
        durable_restore(&wrong, 42)["failure"]["code"],
        "pending_too_large"
    );
    assert_eq!(durable_ack(session, &accepted)["effect"]["kind"], "request");
    durable_close(session);
}

#[test]
fn durable_auth_abi_mutation_rate_limit_is_saved_before_failure_and_stays_recovery_only() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let session = durable_ready_code(43);
    let marker = durable_call(
        session,
        json!({"action":"verify_code","code":"001234","now_ms":3}),
    )["effect"]["write"]
        .clone();
    let request = durable_ack(session, &marker);
    let rate = durable_call(
        session,
        json!({"action":"receive","ticket":request["effect"]["ticket"],"status":429,"body":[],"retry_after":["60"],"received_unix_ms":null,"now_ms":4}),
    );
    assert_eq!(rate["effect"]["kind"], "persist_pending");
    assert_eq!(rate["failure"], Value::Null);
    let failed = durable_ack(session, &rate["effect"]["write"]);
    assert_eq!(failed["effect"]["kind"], "failure");
    assert_eq!(failed["effect"]["failure"]["retry_at_ms"], 60004);
    assert_eq!(failed["state"]["stage"], "recovery_only");
    let restored = durable_restore(&rate["effect"]["write"], 44);
    assert_eq!(restored["effect"]["reason"], "unknown_verification");
    durable_close(restored["session"].as_u64().unwrap());
    durable_close(session);
}

#[test]
fn durable_auth_handles_share_global_capacity_and_do_not_leak_on_failed_open() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let bad = invoke(
        json!({"op":"server_auth_durable_open","flow_id":vec![0;16],"nonce":vec![1;16],"generation":7,"boot_id":vec![9;16],"now_ms":0}),
    );
    assert_eq!(bad["result"]["session"], Value::Null);
    let sessions: Vec<u64> = (50..58).map(durable_open).collect();
    let overflow = invoke(json!({"op":"server_auth_flow_open","generation":7,"nonce":vec![58;16]}));
    assert_eq!(overflow["error"]["code"], "session_limit");
    for session in sessions {
        durable_close(session);
    }
}

fn auth_action(session: u64, durable: bool, action: Value) -> Value {
    let op = if durable {
        "server_auth_session_call"
    } else {
        "server_auth_flow_call"
    };
    let response = invoke(json!({"op":op,"session":session,"action":action}));
    assert_eq!(response["ok"], true, "{response}");
    response["result"].clone()
}

fn auth_response(ticket: Value, now: u64, body: Value) -> Value {
    json!({"action":"receive","ticket":ticket,"status":200,
        "body":serde_json::to_vec(&body).unwrap(),"retry_after":[],"received_unix_ms":null,"now_ms":now})
}

fn auth_fixture_candidate(nonce: u8) -> (u64, Value) {
    auth_fixture_candidate_with_profile(nonce, json!({"id":AUTH_FIXTURE_ACCOUNT}))
}

fn auth_fixture_candidate_with_profile(nonce: u8, profile_body: Value) -> (u64, Value) {
    let response =
        invoke(json!({"op":"server_auth_flow_open","generation":7,"nonce":vec![nonce;16]}));
    assert_eq!(response["ok"], true);
    let session = response["result"]["session"].as_u64().unwrap();
    let sent = auth_action(
        session,
        false,
        json!({"action":"send_code","email":"fixture@example.invalid","mode":"sign_in","now_ms":100}),
    );
    assert_eq!(sent["failure"], Value::Null);
    let ready = auth_action(
        session,
        false,
        auth_response(sent["effect"]["ticket"].clone(), 101, json!({"ttl":300})),
    );
    assert_eq!(ready["state"]["stage"], "awaiting_code");
    let verified = auth_action(
        session,
        false,
        json!({"action":"verify_code","code":"001234","device_name":"Synthetic QA","device_type":"ios","now_ms":102}),
    );
    let body: Vec<u8> = serde_json::from_value(verified["effect"]["body"].clone()).unwrap();
    assert_eq!(
        serde_json::from_slice::<Value>(&body).unwrap()["code"],
        "001234"
    );
    let profile = auth_action(
        session,
        false,
        auth_response(
            verified["effect"]["ticket"].clone(),
            103,
            json!({"is_new":false,"user_id":AUTH_FIXTURE_ACCOUNT,"access_token":"synthetic-access","refresh_token":"synthetic-refresh"}),
        ),
    );
    assert_eq!(profile["effect"]["path"], "/users/me");
    let candidate = auth_action(
        session,
        false,
        auth_response(profile["effect"]["ticket"].clone(), 104, profile_body),
    );
    assert_eq!(candidate["state"]["stage"], "awaiting_vault_commit");
    assert_eq!(candidate["state"]["account_id"], Value::Null);
    assert_eq!(candidate["effect"]["kind"], "credentials_ready");
    assert!(!candidate.to_string().contains("synthetic-access"));
    assert!(!candidate.to_string().contains("synthetic-refresh"));
    (session, candidate["effect"].clone())
}

fn auth_fixture_record(nonce: u8) -> Value {
    let (flow, candidate) = auth_fixture_candidate(nonce);
    let write = auth_action(
        flow,
        false,
        json!({"action":"prepare_credentials_write","expected_revision":8}),
    );
    assert_eq!(write["failure"], Value::Null);
    let ready = auth_action(
        flow,
        false,
        json!({"action":"credentials_committed","ticket":candidate["ticket"],"revision":9,"committed_bytes":write["effect"]["bytes"]}),
    );
    assert_eq!(ready["state"]["stage"], "authenticated");
    assert_eq!(
        invoke(json!({"op":"server_auth_flow_close","session":flow}))["ok"],
        true
    );
    write["effect"].clone()
}

fn auth_restore(record: &Value, nonce: u8) -> u64 {
    let response = invoke(
        json!({"op":"server_auth_session_restore","account_id":AUTH_FIXTURE_ACCOUNT,
        "expected_revision":record["revision"],"generation":7,"nonce":vec![nonce;16],
        "vault_bytes":record["bytes"],"now_ms":200}),
    );
    assert_eq!(response["ok"], true, "{response}");
    assert_eq!(response["result"]["failure"], Value::Null);
    response["result"]["session"].as_u64().unwrap()
}

#[test]
fn server_auth_abi_profile_preserves_presence_and_exact_owner_through_vault_commit() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let (flow, candidate) = auth_fixture_candidate_with_profile(
        31,
        json!({
            "id":AUTH_FIXTURE_ACCOUNT,"display_name":"Имя 🌿","email":null,
            "username":"nexus_fixture","avatar_url":"/avatars/fixture.png","bio":"line one\nline two",
            "created_at":"2024-02-29t14:00:00.123456+03:00","is_online":false,"status":"",
            "local_name":"Локальное имя","last_seen":"opaque fixture time","is_blocked":true,
            "blocked_me":null,"unknown_secret":"PROFILE_UNKNOWN_SECRET_MUST_NOT_LEAK"
        }),
    );
    let query = json!({"action":"profile_capture","credentials_ticket":candidate["ticket"]});
    let captured = auth_action(flow, false, query.clone());
    assert_eq!(captured["failure"], Value::Null);
    let value = &captured["effect"];
    assert_eq!(value["kind"], "profile_capture");
    assert_eq!(value["availability"], "available");
    assert_eq!(value["account_id"], AUTH_FIXTURE_ACCOUNT);
    assert_eq!(value["credentials_ticket"], candidate["ticket"]);
    let mut identity_ticket = candidate["ticket"].clone();
    identity_ticket["kind"] = json!("current_user");
    assert_eq!(value["current_user_ticket"], identity_ticket);
    assert_eq!(
        value["profile"],
        json!({
            "id":AUTH_FIXTURE_ACCOUNT,"display_name":"Имя 🌿",
            "email":{"presence":"null"},
            "username":{"presence":"value","value":"nexus_fixture"},
            "avatar_url":{"presence":"value","value":"/avatars/fixture.png"},
            "bio":{"presence":"value","value":"line one\nline two"},
            "created_at":{"presence":"value","value":"2024-02-29t14:00:00.123456+03:00"},
            "is_online":{"presence":"value","value":false},
            "status":{"presence":"value","value":""},
            "compatibility":{
                "local_name":{"presence":"value","value":"Локальное имя"},
                "last_seen":{"presence":"value","value":"opaque fixture time"},
                "is_blocked":{"presence":"value","value":true},
                "blocked_me":{"presence":"null"}
            }
        })
    );
    assert!(value["issue"].is_null());
    let serialized = value.to_string();
    for secret in [
        "PROFILE_UNKNOWN_SECRET_MUST_NOT_LEAK",
        "synthetic-access",
        "synthetic-refresh",
    ] {
        assert!(!serialized.contains(secret));
    }
    for key in ["owner", "generation", "sequence", "kind"] {
        let mut bad = query.clone();
        bad["credentials_ticket"][key] = match key {
            "owner" => json!(vec![0; 32]),
            "generation" => json!(8),
            "sequence" => json!(999),
            _ => json!("current_user"),
        };
        let rejected = auth_action(flow, false, bad);
        assert!(!rejected["failure"].is_null());
        assert!(rejected["effect"].is_null());
        assert_eq!(auth_action(flow, false, query.clone())["effect"], *value);
    }
    let write = auth_action(
        flow,
        false,
        json!({"action":"prepare_credentials_write","expected_revision":0}),
    );
    let committed = auth_action(
        flow,
        false,
        json!({"action":"credentials_committed",
        "ticket":candidate["ticket"],"revision":1,"committed_bytes":write["effect"]["bytes"]}),
    );
    assert_eq!(committed["state"]["stage"], "authenticated");
    assert_eq!(auth_action(flow, false, query.clone())["effect"], *value);
    assert!(
        auth_action(flow, false, json!({"action":"invalidate","generation":8}))["failure"]
            .is_null()
    );
    let stale = auth_action(flow, false, query);
    assert!(!stale["failure"].is_null());
    assert!(stale["effect"].is_null());
    assert_eq!(
        invoke(json!({"op":"server_auth_flow_close","session":flow}))["ok"],
        true
    );
}

#[test]
fn server_auth_abi_sparse_or_invalid_profile_never_fabricates_values_or_replays_credentials() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    for (nonce, body, issue) in [
        (
            32,
            json!({"id":AUTH_FIXTURE_ACCOUNT}),
            Some(("display_name", "missing_required")),
        ),
        (
            33,
            json!({"id":AUTH_FIXTURE_ACCOUNT,"display_name":"Fixture","email":{"private":"DO_NOT_LEAK"}}),
            Some(("email", "wrong_type")),
        ),
        (
            34,
            json!({"id":AUTH_FIXTURE_ACCOUNT,"display_name":"Fixture"}),
            None,
        ),
    ] {
        let (flow, candidate) = auth_fixture_candidate_with_profile(nonce, body);
        let result = auth_action(
            flow,
            false,
            json!({"action":"profile_capture","credentials_ticket":candidate["ticket"]}),
        );
        assert!(result["failure"].is_null());
        assert_eq!(result["state"]["stage"], "awaiting_vault_commit");
        let capture = &result["effect"];
        if let Some((field, reason)) = issue {
            assert_eq!(capture["availability"], "unavailable");
            assert_eq!(capture["issue"], json!({"field":field,"reason":reason}));
            assert!(capture["profile"].is_null());
        } else {
            assert_eq!(capture["availability"], "available");
            for name in [
                "email",
                "username",
                "avatar_url",
                "bio",
                "created_at",
                "is_online",
                "status",
            ] {
                assert_eq!(capture["profile"][name], json!({"presence":"missing"}));
            }
            for name in ["local_name", "last_seen", "is_blocked", "blocked_me"] {
                assert_eq!(
                    capture["profile"]["compatibility"][name],
                    json!({"presence":"missing"})
                );
            }
        }
        assert!(!result.to_string().contains("DO_NOT_LEAK"));
        assert_eq!(
            auth_action(flow, false, json!({"action":"pending_credentials"}))["effect"],
            candidate
        );
        assert_eq!(
            invoke(json!({"op":"server_auth_flow_close","session":flow}))["ok"],
            true
        );
    }
}

#[test]
fn server_auth_abi_requires_bound_revision_before_login_and_retries_only_vault_write() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let (flow, candidate) = auth_fixture_candidate(21);
    let premature = auth_action(
        flow,
        false,
        json!({"action":"credentials_committed","ticket":candidate["ticket"],"revision":9,"committed_bytes":[]}),
    );
    assert_eq!(premature["failure"]["code"], "invalid_transition");
    assert_eq!(premature["state"]["stage"], "awaiting_vault_commit");
    let write = auth_action(
        flow,
        false,
        json!({"action":"prepare_credentials_write","expected_revision":8}),
    );
    assert_eq!(write["effect"]["expected_revision"], 8);
    assert_eq!(write["effect"]["revision"], 9);
    assert_eq!(write["effect"]["account_id"], AUTH_FIXTURE_ACCOUNT);
    let retry = auth_action(
        flow,
        false,
        json!({"action":"credentials_write_failed","ticket":candidate["ticket"]}),
    );
    assert_eq!(retry["effect"]["kind"], "credentials_ready");
    let repeated = auth_action(
        flow,
        false,
        json!({"action":"prepare_credentials_write","expected_revision":8}),
    );
    assert_eq!(write, repeated);
    let changed = auth_action(
        flow,
        false,
        json!({"action":"prepare_credentials_write","expected_revision":9}),
    );
    assert_eq!(changed["failure"]["code"], "vault_binding_mismatch");
    let wrong = auth_action(
        flow,
        false,
        json!({"action":"credentials_committed","ticket":candidate["ticket"],"revision":10,"committed_bytes":write["effect"]["bytes"]}),
    );
    assert_eq!(wrong["failure"]["code"], "stale_response");
    let committed = auth_action(
        flow,
        false,
        json!({"action":"credentials_committed","ticket":candidate["ticket"],"revision":9,"committed_bytes":write["effect"]["bytes"]}),
    );
    assert_eq!(committed["state"]["stage"], "authenticated");
    assert_eq!(committed["state"]["account_id"], AUTH_FIXTURE_ACCOUNT);
    assert_eq!(
        invoke(json!({"op":"server_auth_flow_close","session":flow}))["ok"],
        true
    );
    assert_eq!(
        invoke(json!({"op":"server_auth_flow_call","session":flow,"action":{"action":"read"}}))["error"]
            ["code"],
        "session_closed"
    );
}

#[test]
fn server_auth_abi_refresh_requires_intent_commit_and_preserves_uncertain_rotation_on_restore() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let record = auth_fixture_record(22);
    let session = auth_restore(&record, 23);
    let intent = auth_action(
        session,
        true,
        json!({"action":"begin_refresh","now_ms":201}),
    );
    assert_eq!(intent["effect"]["kind"], "persist_vault");
    assert_eq!(intent["effect"]["state"], "rotation_pending");
    assert_eq!(intent["state"]["stage"], "awaiting_intent_commit");
    let retry = auth_action(
        session,
        true,
        json!({"action":"vault_write_failed","ticket":intent["effect"]["ticket"]}),
    );
    assert_eq!(retry["effect"], intent["effect"]);
    let request = auth_action(
        session,
        true,
        json!({"action":"vault_committed","ticket":intent["effect"]["ticket"],"committed_bytes":intent["effect"]["bytes"]}),
    );
    assert_eq!(request["effect"]["kind"], "request");
    assert_eq!(request["effect"]["path"], "/refresh-token");
    let duplicate = auth_action(
        session,
        true,
        json!({"action":"begin_refresh","now_ms":202}),
    );
    assert_eq!(duplicate["effect"]["kind"], "in_flight");
    assert_eq!(duplicate["effect"]["ticket"], request["effect"]["ticket"]);
    let unknown = auth_action(
        session,
        true,
        json!({"action":"transport_unknown","ticket":request["effect"]["ticket"]}),
    );
    assert_eq!(unknown["state"]["needs_authentication"], true);
    let token = auth_action(session, true, json!({"action":"access_token"}));
    assert_eq!(token["effect"]["bearer"], Value::Null);
    assert_eq!(
        invoke(json!({"op":"server_auth_session_close","session":session}))["ok"],
        true
    );
    let restored = auth_restore(&intent["effect"], 24);
    let restart = auth_action(
        restored,
        true,
        json!({"action":"begin_refresh","now_ms":203}),
    );
    assert_eq!(restart["failure"]["code"], "reauthentication_required");
    assert_eq!(restart["state"]["needs_authentication"], true);
    assert_eq!(
        invoke(json!({"op":"server_auth_session_close","session":restored}))["ok"],
        true
    );
}

#[test]
fn server_auth_abi_refresh_tokens_publish_only_after_matching_vault_commit() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let record = auth_fixture_record(25);
    let session = auth_restore(&record, 26);
    let other = auth_restore(&record, 27);
    let intent = auth_action(
        session,
        true,
        json!({"action":"begin_refresh","now_ms":201}),
    );
    let cross = auth_action(
        other,
        true,
        json!({"action":"vault_committed","ticket":intent["effect"]["ticket"],"committed_bytes":intent["effect"]["bytes"]}),
    );
    assert_ne!(cross["failure"], Value::Null);
    let request = auth_action(
        session,
        true,
        json!({"action":"vault_committed","ticket":intent["effect"]["ticket"],"committed_bytes":intent["effect"]["bytes"]}),
    );
    let staged = auth_action(
        session,
        true,
        json!({"action":"receive_refresh","ticket":request["effect"]["ticket"],
        "status":200,"body":serde_json::to_vec(&json!({"access_token":"new-synthetic-access","refresh_token":"new-synthetic-refresh","user_id":AUTH_FIXTURE_ACCOUNT})).unwrap(),
        "retry_after":[],"received_unix_ms":null,"now_ms":202}),
    );
    assert_eq!(staged["state"]["stage"], "awaiting_credentials_commit");
    assert_eq!(
        auth_action(session, true, json!({"action":"access_token"}))["effect"]["bearer"],
        "synthetic-access"
    );
    assert_eq!(
        auth_action(session, true, json!({"action":"pending_vault_write"}))["effect"],
        staged["effect"]
    );
    let committed = auth_action(
        session,
        true,
        json!({"action":"vault_committed","ticket":staged["effect"]["ticket"],"committed_bytes":staged["effect"]["bytes"]}),
    );
    assert_eq!(committed["state"]["stage"], "ready");
    assert_eq!(
        auth_action(session, true, json!({"action":"access_token"}))["effect"]["bearer"],
        "new-synthetic-access"
    );
    assert_eq!(
        invoke(json!({"op":"server_auth_session_close","session":session}))["ok"],
        true
    );
    assert_eq!(
        invoke(json!({"op":"server_auth_session_close","session":other}))["ok"],
        true
    );
    let wrong_account = invoke(
        json!({"op":"server_auth_session_restore","account_id":"ae08ab27-f4be-4c98-8cc8-37be6238dbaa",
        "expected_revision":record["revision"],"generation":7,"nonce":vec![28;16],"vault_bytes":record["bytes"],"now_ms":200}),
    );
    assert_eq!(wrong_account["result"]["session"], Value::Null);
    assert_eq!(
        wrong_account["result"]["failure"]["code"],
        "vault_binding_mismatch"
    );
}

#[test]
fn server_auth_abi_local_revocation_settles_pending_cas_without_releasing_refresh() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let record = auth_fixture_record(29);
    let session = auth_restore(&record, 30);
    let intent = auth_action(
        session,
        true,
        json!({"action":"begin_refresh","now_ms":201}),
    );
    let revoke = auth_action(
        session,
        true,
        json!({"action":"begin_local_revocation","now_ms":202}),
    );
    assert_eq!(revoke["effect"]["kind"], "in_flight");
    assert_eq!(revoke["effect"]["ticket"], intent["effect"]["ticket"]);
    assert_eq!(
        auth_action(session, true, json!({"action":"access_token"}))["effect"]["bearer"],
        Value::Null
    );
    // The exact earlier CAS may have committed. Its receipt now releases a
    // successor tombstone, never the queued refresh HTTP request.
    let tombstone = auth_action(
        session,
        true,
        json!({"action":"vault_committed","ticket":intent["effect"]["ticket"],"committed_bytes":intent["effect"]["bytes"]}),
    );
    assert_eq!(tombstone["effect"]["kind"], "persist_vault");
    assert_eq!(tombstone["effect"]["state"], "revoked");
    assert_eq!(
        tombstone["effect"]["expected_revision"],
        intent["effect"]["revision"]
    );
    let encoded: Vec<u8> = serde_json::from_value(tombstone["effect"]["bytes"].clone()).unwrap();
    assert!(
        !String::from_utf8(encoded)
            .unwrap()
            .contains("synthetic-refresh")
    );
    let ready = auth_action(
        session,
        true,
        json!({"action":"vault_committed","ticket":tombstone["effect"]["ticket"],"committed_bytes":tombstone["effect"]["bytes"]}),
    );
    assert_eq!(ready["effect"]["kind"], "reauthentication_required");
    assert_eq!(
        invoke(json!({"op":"server_auth_session_close","session":session}))["ok"],
        true
    );
    let restored = auth_restore(&tombstone["effect"], 31);
    assert_eq!(
        auth_action(restored, true, json!({"action":"access_token"}))["effect"]["bearer"],
        Value::Null
    );
    assert_eq!(
        invoke(json!({"op":"server_auth_session_close","session":restored}))["ok"],
        true
    );
}
fn store_result(command: Value) -> Value {
    let response = invoke(command);
    assert_eq!(response["ok"], true, "{response}");
    serde_json::from_str(response["result"]["result_json"].as_str().unwrap()).unwrap()
}
struct Fixture(PathBuf);
impl Fixture {
    fn new() -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(1);
        let path = std::env::temp_dir().join(format!(
            "nexus-ffi-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&path).unwrap();
        Self(path)
    }
    fn database(&self) -> PathBuf {
        self.0.join("synthetic.sqlite")
    }
    fn open(&self) -> u64 {
        let result = invoke(
            json!({"op":"open", "path":self.database(), "account":"synthetic", "actor":"self"}),
        );
        assert_eq!(result["ok"], true, "{result}");
        result["result"]["session"].as_u64().unwrap()
    }
}

fn live_payload() -> Value {
    json!({"codec":"nexus.native.projection.v1","bytesBase64":"AP9E","messages":[{"kind":"message","destinationPeerID":"-99","destinationThreadID":null,"text":"Привет 🐳\nworld","forwardSource":null,"groupKey":null,"entities":[{"offset":7,"length":2,"kind":"customEmoji","data":"9223372036854775807"}],"reply":null,"storyReply":null,"options":{"silent":true,"scheduleTime":null,"sendAsPeerID":null,"effectID":"9007199254740993","forwardHideNames":false,"forwardHideCaptions":false},"mediaReferences":[],"extensions":[{"typeName":"FutureAttribute","codec":"postbox.attribute.v1","bytesBase64":"AP8="}]}]})
}

#[test]
fn live_command_abi_consumes_exact_snapshot_and_recovers_projection_receipt() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let open = json!({"op":"messaging_live_command_open","path":fixture.database(),"context":{"accountID":"account","actorID":"actor"},"source_id":"source","source_epoch":"epoch","require_existing":false});
    let opened = invoke(open.clone());
    assert_eq!(opened["ok"], true, "{opened}");
    let session = opened["result"]["session"].as_u64().unwrap();
    let scope = json!({"peerID":"-99","threadID":null});
    let save = json!({"scope":scope,"editorID":"editor","generation":0,"draftID":"draft","expectedRevision":0,"snapshotBase64":"QQ=="});
    let saved = store_result(
        json!({"op":"messaging_live_command_draft_save","session":session,"request_json":save.to_string()}),
    );
    let source = fixture.0.join("recording");
    fs::write(&source, b"raw").unwrap();
    let preparation = json!({"operationID":"operation","scope":scope,"draft":saved["witness"],"consumptionProjectionBase64":"cmV0YWluIHVuc2VudCB0ZXh0","inputFingerprint":"a".repeat(64),"codec":"nexus.native.enqueue.prepare.v1","payloadBase64":"AP9E","media":[{"resourceID":"original-recording","sourcePath":source,"size":3}]});
    let prepared = store_result(
        json!({"op":"messaging_live_command_prepare","session":session,"request_json":preparation.to_string()}),
    );
    fs::remove_file(source).unwrap();
    let preparations =
        store_result(json!({"op":"messaging_live_command_preparations","session":session}));
    assert_eq!(
        preparations["preparations"][0]["fingerprint"],
        prepared["fingerprint"]
    );
    let request = json!({"operationID":"operation","kind":"send","scope":scope,"draft":saved["witness"],"consumptionProjectionBase64":"cmV0YWluIHVuc2VudCB0ZXh0","preparationFingerprint":prepared["fingerprint"],"payload":live_payload(),"targets":[],"media":[]});
    let command = store_result(
        json!({"op":"messaging_live_command_admit","session":session,"request_json":request.to_string()}),
    );
    assert_eq!(command["networkAuthorized"], false);
    assert_eq!(command["payload"], live_payload());
    let current = store_result(
        json!({"op":"messaging_live_command_draft_current","session":session,"scope":scope}),
    );
    assert_eq!(current["consumed"], true);
    assert_eq!(
        current["consumptionProjectionBase64"],
        "cmV0YWluIHVuc2VudCB0ZXh0"
    );
    invoke(json!({"op":"messaging_live_command_close","session":session}));
    let mut reopen = open;
    reopen["require_existing"] = json!(true);
    let opened = invoke(reopen);
    assert_eq!(opened["ok"], true, "{opened}");
    let session = opened["result"]["session"].as_u64().unwrap();
    let pending = store_result(json!({"op":"messaging_live_command_pending","session":session}));
    assert_eq!(pending["commands"][0]["clientIDs"], command["clientIDs"]);
    assert_eq!(pending["nextSequence"], Value::Null);
    let receipt = json!({"operationID":"operation","fingerprint":command["fingerprint"],"nativeIDs":["-99:-3:1"],"disposition":"applied"});
    let projected = store_result(
        json!({"op":"messaging_live_command_projected","session":session,"receipt_json":receipt.to_string()}),
    );
    assert_eq!(projected["projectionState"], "projected");
    let replay = store_result(
        json!({"op":"messaging_live_command_admit","session":session,"request_json":request.to_string()}),
    );
    assert_eq!(replay["replayed"], true);
    assert_eq!(replay["receipt"], receipt);
    let check = store_result(
        json!({"op":"messaging_live_command_dispatch_check","session":session,"native_id":"-99:-3:1"}),
    );
    assert_eq!(check["eligible"], true);
    // Complete native t7 plain text record, with neither form of delivery nonce.
    let missing_nonces = "AAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAAdGV4dAAAAAAAAAAAAAAAAA==";
    let dispatch = |id: &str, key: &str| {
        store_result(
            json!({"op":"messaging_live_command_dispatch_check","session":session,"native_id":id,
            "history_record":{"keyBase64":key,"payloadBase64":missing_nonces}}),
        )
    };
    // The original command carries formatting, an extension and media. Its
    // previously established dispatch policy continues to apply.
    assert_eq!(
        dispatch("-99:-3:1", "/////////53////9AAAAAAAAAAE=")["reason"],
        "projected"
    );
    let mut plain = live_payload();
    let member = &mut plain["messages"][0];
    member["extensions"] = json!([]);
    member["entities"] = json!([]);
    member["options"]["silent"] = json!(false);
    member["options"]["effectID"] = Value::Null;
    let plain_request = json!({"operationID":"plain","kind":"send","scope":scope,"draft":null,
        "consumptionProjectionBase64":null,"preparationFingerprint":null,
        "payload":plain,"targets":[],"media":[]});
    let command = store_result(
        json!({"op":"messaging_live_command_admit","session":session,"request_json":plain_request.to_string()}),
    );
    let receipt = json!({"operationID":"plain","fingerprint":command["fingerprint"],"nativeIDs":["-99:-3:25"],"disposition":"applied"});
    store_result(
        json!({"op":"messaging_live_command_projected","session":session,"receipt_json":receipt.to_string()}),
    );
    let check = dispatch("-99:-3:25", "/////////53////9AAAAAAAAABk=");
    assert_eq!(check["reason"], "projection_identity_mismatch");
    assert_eq!(check["eligible"], false);
    invoke(json!({"op":"messaging_live_command_close","session":session}));
}

#[test]
fn live_command_abi_rejects_malformed_requests_forged_resend_evidence_and_missing_store() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let mut open = json!({"op":"messaging_live_command_open","path":fixture.database(),"context":{"accountID":"account","actorID":"actor"},"source_id":"source","source_epoch":"epoch","require_existing":true});
    assert_eq!(invoke(open.clone())["error"]["code"], "conflict");
    assert!(!fixture.database().exists());
    open["require_existing"] = json!(false);
    let opened = invoke(open);
    let session = opened["result"]["session"].as_u64().unwrap();
    let malformed = r#"{"operationID":"one","operationID":"two"}"#;
    assert_eq!(
        invoke(
            json!({"op":"messaging_live_command_admit","session":session,"request_json":malformed})
        )["error"]["code"],
        "invalid_input"
    );
    let resend = json!({"operationID":"resend","kind":"resend","scope":{"peerID":"-99","threadID":null},"draft":null,"consumptionProjectionBase64":null,"preparationFingerprint":null,"payload":live_payload(),"targets":[{"operationID":null,"clientID":null,"nativeID":"-99:-3:1"}],"media":[]});
    assert_eq!(
        invoke(
            json!({"op":"messaging_live_command_admit","session":session,"request_json":resend.to_string()})
        )["error"]["code"],
        "invalid_transition"
    );
    let mut forged = resend;
    forged["resendProvenance"] = json!({"neverDispatched":true});
    assert_eq!(
        invoke(
            json!({"op":"messaging_live_command_admit","session":session,"request_json":forged.to_string()})
        )["error"]["code"],
        "invalid_input"
    );
    let pending = store_result(json!({"op":"messaging_live_command_pending","session":session}));
    assert_eq!(pending["commands"], json!([]));
    invoke(json!({"op":"messaging_live_command_close","session":session}));
}

#[test]
fn native_history_abi_stages_complete_transactions_and_fences_missing_acknowledged_files() {
    use nexus_core::storage::native_history::{Change, Chunk, DraftCursor, Manifest};
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let source = "4602B386-39E0-44A4-9B2C-FF22AEE8AF6D";
    let epoch = "AC6810CB-F8F5-49CD-9204-992C22A25278";
    let open = json!({"op":"messaging_native_history_open","path":fixture.database(),"context":{"accountID":"native-history","actorID":"self"},"source_id":source,"source_epoch":epoch,"tables":["t2","t9"],"acknowledged_cursor":null});
    let mut omitted = open.clone();
    omitted
        .as_object_mut()
        .unwrap()
        .remove("acknowledged_cursor");
    assert_eq!(invoke(omitted)["ok"], false);
    let opened = invoke(open.clone());
    assert_eq!(opened["ok"], true, "{opened}");
    let session = opened["result"]["session"].as_u64().unwrap();
    let draft = DraftCursor {
        source_id: source.into(),
        last_sequence: 0,
        last_event_id: None,
        last_fingerprint: None,
    };
    let manifest = Manifest {
        source_id: source.into(),
        source_epoch: epoch.into(),
        sequence: 1,
        transaction_id: format!("{epoch}:1"),
        kind: "baseline".into(),
        previous_sequence: 0,
        previous_transaction_id: None,
        previous_fingerprint: None,
        tables: vec!["t2".into(), "t9".into()],
        draft_before: draft.clone(),
        draft_after: draft,
        chunk_count: 2,
        transaction_fingerprint: "0".repeat(64),
    };
    let mut chunks = vec![
        Chunk {
            manifest: manifest.clone(),
            chunk_index: 0,
            chunk_fingerprint: String::new(),
            changes: vec![Change {
                table: "t2".into(),
                key_base64: "//////////8=".into(),
                before_base64: None,
                after_base64: Some("AP8=".into()),
            }],
        },
        Chunk {
            manifest: manifest.clone(),
            chunk_index: 1,
            chunk_fingerprint: String::new(),
            changes: vec![Change {
                table: "t9".into(),
                key_base64: "AA==".into(),
                before_base64: None,
                after_base64: Some("".into()),
            }],
        },
    ];
    for chunk in &mut chunks {
        chunk.chunk_fingerprint = chunk.fingerprint();
    }
    let fingerprint = manifest.fingerprint(
        &chunks
            .iter()
            .map(|c| c.chunk_fingerprint.clone())
            .collect::<Vec<_>>(),
    );
    for chunk in &mut chunks {
        chunk.manifest.transaction_fingerprint = fingerprint.clone();
    }
    let apply = |session, chunk: &Chunk| json!({"op":"messaging_native_history_apply_chunk","session":session,"chunk_json":chunk.to_value().to_string()});
    let staged = store_result(apply(session, &chunks[0]));
    assert_eq!(staged["cursor"]["lastSequence"], 0);
    assert_eq!(staged["ackCursor"], Value::Null);
    assert_eq!(staged["pending"]["receivedChunks"], 1);
    assert_eq!(staged["networkAuthorized"], false);
    assert_eq!(
        invoke(json!({"op":"messaging_native_history_close","session":session}))["ok"],
        true
    );
    let reopened = invoke(open.clone());
    assert_eq!(reopened["ok"], true, "{reopened}");
    let session = reopened["result"]["session"].as_u64().unwrap();
    let committed = store_result(apply(session, &chunks[1]));
    assert_eq!(committed["committed"], true);
    assert_eq!(committed["ackCursor"], committed["cursor"]);
    assert_eq!(committed["pending"], Value::Null);
    let page = json!({"op":"messaging_native_history_page","session":session,"expected_cursor":committed["cursor"],"after":null,"limit":1});
    let first = store_result(page.clone());
    assert_eq!(first["rowCount"], 2);
    assert_eq!(first["records"].as_array().unwrap().len(), 1);
    let mut second = page.clone();
    second["after"] = first["next"].clone();
    let second = store_result(second);
    assert_eq!(second["records"][0]["payloadBase64"], "");
    assert_eq!(second["snapshotFingerprint"], first["snapshotFingerprint"]);
    assert_eq!(second["next"], Value::Null);
    let begin = json!({"op":"messaging_native_history_read_begin","session":session,
        "expected_cursor":committed["cursor"],"expected_draft_cursor":committed["draftCursor"],
        "tables":[{"table":"t2","keyPolicy":"blob-v1"},{"table":"t9","keyPolicy":"blob-v1"}]});
    let mut incomplete = begin.clone();
    incomplete
        .as_object_mut()
        .unwrap()
        .remove("expected_draft_cursor");
    assert_eq!(invoke(incomplete)["ok"], false);
    let pinned = store_result(begin.clone());
    let read_id = pinned["readID"].as_u64().unwrap();
    assert_eq!(pinned["cursor"], committed["cursor"]);
    assert_eq!(pinned["storage"], "rust");
    assert_eq!(pinned["networkAuthorized"], false);
    assert_eq!(invoke(begin)["error"]["code"], "read_busy");
    assert_eq!(
        invoke(apply(session, &chunks[1]))["error"]["code"],
        "read_busy"
    );
    assert_eq!(
        store_result(json!({"op":"messaging_native_history_status","session":session}))["cursor"],
        committed["cursor"]
    );
    let get = json!({"op":"messaging_native_history_read_get","session":session,"read_id":read_id,"table":"t2","key_base64":"//////////8="});
    assert_eq!(store_result(get.clone())["payloadBase64"], "AP8=");
    assert_eq!(
        store_result(
            json!({"op":"messaging_native_history_read_exists","session":session,"read_id":read_id,"table":"t9","key_base64":"AA=="})
        )["exists"],
        true
    );
    let query = json!({"op":"messaging_native_history_read_query","session":session,"read_id":read_id,"table":"t2",
        "lower":null,"upper":null,"direction":"ascending","after_base64":null,"limit":512,"include_values":true});
    let read_page = store_result(query.clone());
    assert_eq!(
        read_page["records"],
        json!([{"keyBase64":"//////////8=","payloadBase64":"AP8="}])
    );
    assert!(read_page["nextBase64"].is_null());
    let mut missing = query.clone();
    missing.as_object_mut().unwrap().remove("after_base64");
    assert_eq!(invoke(missing)["ok"], false);
    let mut extra = query;
    extra["future"] = json!(true);
    assert_eq!(invoke(extra)["ok"], false);
    assert_eq!(
        store_result(
            json!({"op":"messaging_native_history_read_count","session":session,"read_id":read_id,"table":"t2","lower":null,"upper":null})
        )["count"],
        1
    );
    assert_eq!(
        invoke(
            json!({"op":"messaging_native_history_read_end","session":session,"read_id":read_id + 1})
        )["error"]["code"],
        "read_closed"
    );
    assert_eq!(
        store_result(
            json!({"op":"messaging_native_history_read_end","session":session,"read_id":read_id})
        )["ended"],
        true
    );
    assert_eq!(invoke(get)["error"]["code"], "read_closed");
    let mut bad = page;
    bad["expected_cursor"]
        .as_object_mut()
        .unwrap()
        .remove("lastFingerprint");
    assert_eq!(invoke(bad)["ok"], false);
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_status","session":session}))["error"]["code"],
        "session_closed"
    );
    assert_eq!(
        invoke(json!({"op":"messaging_native_history_close","session":session}))["ok"],
        true
    );
    let absent = Fixture::new();
    let mut blocked = open;
    blocked["path"] = json!(absent.database());
    blocked["acknowledged_cursor"] = committed["cursor"].clone();
    assert_eq!(invoke(blocked)["error"]["code"], "conflict");
    assert!(!absent.database().exists());
    assert_eq!(fs::read_dir(&absent.0).unwrap().count(), 0);
}

#[test]
fn native_media_read_abi_is_scoped_and_preserves_binary_objects_and_message_references() {
    use nexus_core::storage::native_history::{Change, Chunk, DraftCursor, Manifest};
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let source = "4602B386-39E0-44A4-9B2C-FF22AEE8AF6D";
    let epoch = "AC6810CB-F8F5-49CD-9204-992C22A25278";
    let tables = vec!["t6".to_owned(), "t7".to_owned()];
    let opened = invoke(
        json!({"op":"messaging_native_history_open","path":fixture.database(),"context":{"accountID":"native-media","actorID":"self"},"source_id":source,"source_epoch":epoch,"tables":tables,"acknowledged_cursor":null}),
    );
    let session = opened["result"]["session"].as_u64().unwrap();
    let draft = DraftCursor {
        source_id: source.into(),
        last_sequence: 0,
        last_event_id: None,
        last_fingerprint: None,
    };
    let mut chunk = Chunk {
        manifest: Manifest {
            source_id: source.into(),
            source_epoch: epoch.into(),
            sequence: 1,
            transaction_id: format!("{epoch}:1"),
            kind: "baseline".into(),
            previous_sequence: 0,
            previous_transaction_id: None,
            previous_fingerprint: None,
            tables,
            draft_before: draft.clone(),
            draft_after: draft.clone(),
            chunk_count: 1,
            transaction_fingerprint: "0".repeat(64),
        },
        chunk_index: 0,
        chunk_fingerprint: String::new(),
        changes: [
            ("AAAAAAAAAAAAAAAB", "AAwAAAABXwX7////AQAAAP/+////"),
            ("///////////////+", "Afb/////////9f////T////z////"),
            ("AAAAAP/////////+", "TQ=="),
        ]
        .into_iter()
        .map(|(key, payload)| Change {
            table: "t6".into(),
            key_base64: key.into(),
            before_base64: None,
            after_base64: Some(payload.into()),
        })
        .collect(),
    };
    chunk.chunk_fingerprint = chunk.fingerprint();
    chunk.manifest.transaction_fingerprint = chunk
        .manifest
        .fingerprint(std::slice::from_ref(&chunk.chunk_fingerprint));
    let cursor = store_result(json!({"op":"messaging_native_history_apply_chunk","session":session,"chunk_json":chunk.to_value().to_string()}))["cursor"].clone();
    let begin = |table| {
        store_result(json!({"op":"messaging_native_history_read_begin","session":session,"expected_cursor":cursor,
        "expected_draft_cursor":draft,"tables":[{"table":table,"keyPolicy":"blob-v1"}]}))["readID"].clone()
    };
    let request = |read: &Value, namespace: i32, id: i64| json!({"op":"messaging_native_history_read_media","session":session,"read_id":read,"id":{"namespace":namespace,"id":id}});
    let end = |read: &Value| {
        store_result(
            json!({"op":"messaging_native_history_read_end","session":session,"read_id":read}),
        )
    };
    let limited = begin("t7");
    assert_eq!(
        invoke(request(&limited, 0, 1))["error"]["code"],
        "invalid_input"
    );
    end(&limited);
    let read = begin("t6");
    let direct = store_result(request(&read, 0, 1));
    assert_eq!(
        direct,
        json!({"readID":read,"cursor":cursor,"id":{"namespace":0,"id":1},"media":{"kind":"direct","bytesBase64":"AV8F+////wEAAAD/","referenceCount":-2}})
    );
    assert_eq!(
        store_result(request(&read, -1, -2))["media"],
        json!({"kind":"messageReference","messageID":{"peerID":-10,"namespace":-11,"id":-12},"timestamp":-13})
    );
    assert!(store_result(request(&read, 1, -2))["media"].is_null());
    assert_eq!(invoke(request(&read, 0, -2))["error"]["code"], "conflict");
    assert_eq!(store_result(request(&read, 0, 1)), direct);
    for id in [
        json!({"namespace":0,"id":true}),
        json!({"namespace":0,"id":u64::MAX}),
        json!({"namespace":4294967296i64,"id":1}),
        json!({"namespace":0,"id":1,"fileAvailable":true}),
    ] {
        let mut malformed = request(&read, 0, 1);
        malformed["id"] = id;
        assert_eq!(invoke(malformed)["error"]["code"], "invalid_request");
    }
    end(&read);
    assert_eq!(invoke(request(&read, 0, 1))["error"]["code"], "read_closed");
    assert_eq!(
        invoke(json!({"op":"messaging_native_history_close","session":session}))["result"]["closed"],
        true
    );
}

#[test]
fn native_journal_abi_retains_nulls_exact_ids_and_acknowledges_only_committed_batches() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let source = "C2CBBF23-CB51-4FCA-9D2B-57DE8BFBF21E";
    let open = json!({"op":"messaging_native_journal_open","path":fixture.database(),"context":{"accountID":"local-journal","actorID":"self"},"source_id":source});
    let response = invoke(open.clone());
    assert_eq!(response["ok"], true, "{response}");
    let session = response["result"]["session"].as_u64().unwrap();
    let first = json!({"sequence":1,"eventID":format!("{source}:1"),"kind":"thread","chatID":"9223372036854775807","threadID":"9007199254740993","beforeBase64":null,"afterBase64":"AAECA/8="});
    let batch = |events: Vec<Value>| json!({"sourceID":source,"events":events}).to_string();
    let apply = |session, raw: String| json!({"op":"messaging_native_journal_apply","session":session,"batch_json":raw});
    let result = store_result(apply(session, batch(vec![first.clone()])));
    assert_eq!(result["lastSequence"], 1);
    assert_eq!(result["ackSequence"], 1);
    assert_eq!(result["networkAuthorized"], false);
    assert_eq!(result["authority"], "native");
    let mut second = first.clone();
    second["sequence"] = json!(2);
    second["eventID"] = json!(format!("{source}:2"));
    second["beforeBase64"] = json!("AAECA/8=");
    second["afterBase64"] = Value::Null;
    let mut malformed = second.clone();
    malformed.as_object_mut().unwrap().remove("afterBase64");
    let rejected = invoke(apply(session, batch(vec![malformed])));
    assert_eq!(rejected["error"]["code"], "invalid_input");
    assert_eq!(rejected["error"]["reload_required"], false);
    let cleared = store_result(apply(session, batch(vec![second])));
    assert_eq!(cleared["lastSequence"], 2);
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_close","session":session}))["result"]["closed"],
        true
    );
    let reopened = invoke(open);
    assert_eq!(reopened["ok"], true, "{reopened}");
    let session = reopened["result"]["session"].as_u64().unwrap();
    let replay = store_result(apply(session, batch(vec![first])));
    assert_eq!(replay["ackSequence"], 1);
    assert_eq!(replay["lastSequence"], 2);
    assert_eq!(replay["replayed"], 1);
    let read = store_result(
        json!({"op":"messaging_native_journal_read","session":session,"kind":"thread","chat_id":"9223372036854775807","thread_id":"9007199254740993"}),
    );
    assert_eq!(read["observed"], true);
    assert_eq!(read["initialBase64"], "AAECA/8=");
    assert!(read["afterBase64"].is_null());
    let reloaded = store_result(json!({"op":"messaging_native_journal_reload","session":session}));
    assert_eq!(reloaded["lastSequence"], 2);
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_close","session":session}))["result"]["closed"],
        true
    );
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_status","session":session}))["error"]["code"],
        "session_closed"
    );
}

#[test]
fn native_journal_snapshot_abi_requires_explicit_cursor_and_retains_exact_values() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let source = "F4C236DF-BF5D-4DE5-86CB-A9714FB297A8";
    let opened = invoke(
        json!({"op":"messaging_native_journal_open","path":fixture.database(),"context":{"accountID":"snapshot-account","actorID":"self"},"source_id":source}),
    );
    assert_eq!(opened["ok"], true);
    let session = opened["result"]["session"].as_u64().unwrap();
    let request = json!({"op":"messaging_native_journal_snapshot","session":session,"expected_sequence":0,"expected_event_id":null,"expected_fingerprint":null});
    let empty = store_result(request.clone());
    assert_eq!(empty["records"], json!([]));
    for missing in [
        "expected_sequence",
        "expected_event_id",
        "expected_fingerprint",
    ] {
        let mut malformed = request.clone();
        malformed.as_object_mut().unwrap().remove(missing);
        assert_eq!(invoke(malformed)["error"]["code"], "invalid_request");
    }
    let duplicate = format!(
        "{{\"version\":1,\"command\":{{\"op\":\"messaging_native_journal_snapshot\",\"session\":{session},\"expected_sequence\":0,\"expected_sequence\":0,\"expected_event_id\":null,\"expected_fingerprint\":null}}}}"
    );
    assert_eq!(
        invoke_bytes(duplicate.as_bytes())["error"]["code"],
        "invalid_request"
    );
    let raw = json!({"sourceID":source,"events":[{"sequence":1,"eventID":format!("{source}:1"),"kind":"thread","chatID":"-9223372036854775808","threadID":"9007199254740993","beforeBase64":null,"afterBase64":"AAECA/8="}]}).to_string();
    let cursor = store_result(
        json!({"op":"messaging_native_journal_apply","session":session,"batch_json":raw}),
    );
    assert_eq!(invoke(request)["error"]["code"], "conflict");
    let valid = json!({"op":"messaging_native_journal_snapshot","session":session,"expected_sequence":cursor["lastSequence"],"expected_event_id":cursor["lastEventID"],"expected_fingerprint":cursor["lastFingerprint"]});
    let snapshot = store_result(valid);
    assert_eq!(
        snapshot["records"],
        json!([{"kind":"thread","chatID":"-9223372036854775808","threadID":"9007199254740993","sequence":1,"initialSequence":1,"initialBase64":"AAECA/8=","payloadBase64":"AAECA/8="}])
    );
    assert_eq!(snapshot["cursor"]["authority"], "native");
    assert_eq!(snapshot["writeIngress"], "native_commit_journal");
    assert_eq!(snapshot["storage"], "rust");
    assert_eq!(snapshot["networkAuthorized"], false);
    assert_eq!(snapshot["snapshotFingerprint"].as_str().unwrap().len(), 64);
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_close","session":session}))["ok"],
        true
    );
}

#[test]
fn messaging_store_bridge_atomically_enqueues_and_replays_without_network_authority() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let context = json!({"accountID":"store-qualified","actorID":"self"});
    let scope =
        json!({"accountID":"store-qualified","actorID":"self","chatID":"chat","lane":"regular"});
    let draft_scope = json!({"accountID":"store-qualified","actorID":"self","chatID":"chat"});
    let open = json!({"op":"messaging_open","path":fixture.database(),"context":context});
    let opened = invoke(open.clone());
    assert_eq!(opened["ok"], true, "{opened}");
    assert_eq!(opened["result"]["qualification_only"], true);
    assert_eq!(opened["result"]["network_authorized"], false);
    let session = opened["result"]["session"].as_u64().unwrap();
    let id = "71000000-0000-4000-8000-000000000001";
    let doc = format!(
        r#"{{"id":"{id}","text":"A😀B","unknown":{},"content":{{"blocks":[{{"kind":"table","rows":[]}}]}}}}"#,
        "9".repeat(400)
    );
    let save = format!(
        r#"{{"op":"save","operationID":"save/1","expectedRevision":0,"atMilliseconds":1,"document":{doc}}}"#
    );
    let saved = store_result(
        json!({"op":"messaging_draft_call","session":session,"scope":draft_scope,"command_json":save}),
    );
    assert!(saved.to_string().contains(&"9".repeat(400)));
    let duplicate = invoke(
        json!({"op":"messaging_draft_call","session":session,"scope":draft_scope,"command_json":"{\"op\":\"read\",\"op\":\"consume\"}"}),
    );
    assert_eq!(duplicate["error"]["code"], "invalid_document");
    let message = json!({"accountID":"store-qualified","actorID":"self","chatID":"chat","lane":"regular", "messageKey":"message/1","clientID":"client/1","order":{"timestamp":2,"namespace":-1,"id":1},"source":{"draft":serde_json::from_str::<Value>(&doc).unwrap()}});
    let enqueue = json!({"op":"messaging_enqueue_from_draft","session":session,"scope":scope,"operation_id":"enqueue/1","expected_draft_revision":1,"draft_id":id,"at_milliseconds":2,"documents_json":json!([message]).to_string()});
    let first = store_result(enqueue.clone());
    assert_eq!(first, store_result(enqueue));
    let empty = store_result(
        json!({"op":"messaging_draft_call","session":session,"scope":draft_scope,"command_json":"{\"op\":\"read\"}"}),
    );
    assert!(empty["draft"].is_null());
    let history =
        store_result(json!({"op":"messaging_history","session":session,"scope":scope,"limit":1}));
    assert_eq!(history["messages"], json!([message]));
    assert_eq!(
        invoke(json!({"op":"messaging_draft_snapshot","session":session,"scope":draft_scope}))["error"]
            ["code"],
        "session_closed"
    );
    let start =
        json!({"op":"begin_attempt","expectedRevision":0,"atMilliseconds":3,"token":"attempt/1"});
    let start_command = json!({"op":"messaging_outbox_execute","session":session,"scope":scope,"message_key":"message/1","operation_id":"start/1","command_json":start.to_string()});
    let first_claim = store_result(start_command.clone());
    assert_eq!(first_claim["networkAuthorized"], false);
    assert_eq!(
        invoke(json!({"op":"messaging_close","session":session}))["ok"],
        true
    );
    let reopened = invoke(open);
    assert_eq!(reopened["ok"], true, "{reopened}");
    let next = reopened["result"]["session"].as_u64().unwrap();
    let mut repeated = start_command;
    repeated["session"] = json!(next);
    let replay = store_result(repeated);
    assert_eq!(replay["replayed"], true);
    assert_eq!(replay["networkAuthorized"], false);
    assert_eq!(replay["currentOutbox"]["state"], "awaiting_reconciliation");
    let page = store_result(json!({"op":"messaging_outbox_page","session":next,"limit":1}));
    assert_eq!(page["records"][0]["state"], "awaiting_reconciliation");
    assert_eq!(
        invoke(json!({"op":"messaging_close","session":next}))["ok"],
        true
    );
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn rejects_unknown_duplicate_and_future_commands() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    for request in [
        r#"{"version":1,"version":1,"command":{"op":"read","session":1}}"#,
        r#"{"version":1,"command":{"op":"read","session":1,"session":2}}"#,
        r#"{"version":1,"command":{"op":"read","session":1,"unknown":true}}"#,
        r#"{"version":1,"command":{"op":"replace_everything"}}"#,
    ] {
        assert_eq!(
            invoke_bytes(request.as_bytes())["error"]["code"],
            "invalid_request"
        );
    }
    assert_eq!(
        invoke_bytes(br#"{"version":2,"command":{"op":"read","session":1}}"#)["error"]["code"],
        "unsupported_version"
    );
}

#[test]
fn rich_messaging_draft_bridge_roundtrips_and_fences_consumed_slots() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let context = json!({"accountID":"synthetic-rich", "actorID":"self"});
    let scope = json!({"accountID":"synthetic-rich", "actorID":"self", "chatID":"chat", "threadID":"topic"});
    let opened =
        invoke(json!({"op":"messaging_draft_open", "path":fixture.database(), "context":context}));
    assert_eq!(opened["ok"], true, "{opened}");
    let session = opened["result"]["session"].as_u64().unwrap();
    let id = "51000000-0000-4000-8000-000000000001";
    let document: Value = serde_json::from_str(&format!(r#"{{"id":"{id}","text":"A😀B","selection":{{"offset":1,"length":2}},"future":{},"composeInputState":{{"content":{{"blocks":[{{"kind":"table","rows":[]}}]}}}}}}"#, "9".repeat(400))).unwrap();
    let command = json!({"op":"save","operationID":"61000000-0000-4000-8000-000000000001","expectedRevision":0,"atMilliseconds":1,"document":document});
    let saved = invoke_draft(session, scope.clone(), command);
    assert_eq!(saved["ok"], true, "{saved}");
    let saved_json = saved["result"]["result_json"].as_str().unwrap();
    assert!(saved_json.contains(&"9".repeat(400)));
    assert!(saved_json.contains("composeInputState"));
    let consumed = invoke_draft(
        session,
        scope.clone(),
        json!({
            "op":"consume","operationID":"61000000-0000-4000-8000-000000000002","expectedRevision":1,"atMilliseconds":2,"draftID":id
        }),
    );
    assert_eq!(consumed["ok"], true, "{consumed}");
    let late = invoke_draft(
        session,
        scope.clone(),
        json!({
            "op":"save","operationID":"61000000-0000-4000-8000-000000000003","expectedRevision":1,"atMilliseconds":3,"document":document
        }),
    );
    assert!(
        matches!(
            late["error"]["code"].as_str(),
            Some("conflict" | "stale_draft")
        ),
        "{late}"
    );
    assert_eq!(
        invoke(json!({"op":"messaging_draft_close","session":session}))["ok"],
        true
    );
    let reopened =
        invoke(json!({"op":"messaging_draft_open","path":fixture.database(),"context":context}));
    let second = reopened["result"]["session"].as_u64().unwrap();
    let read = invoke_draft(second, scope, json!({"op":"read"}));
    let result: Value =
        serde_json::from_str(read["result"]["result_json"].as_str().unwrap()).unwrap();
    assert_eq!(result["revision"], 2);
    assert!(result["draft"].is_null());
    let denied = invoke_draft(
        second,
        json!({"accountID":"other","actorID":"self","chatID":"chat"}),
        json!({"op":"read"}),
    );
    assert_eq!(denied["error"]["code"], "permission_denied");
    assert_eq!(
        invoke(json!({"op":"messaging_draft_close","session":second}))["ok"],
        true
    );
}

#[test]
fn invalid_handles_never_alias_pointers_or_open_an_account() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    assert_eq!(
        invoke(json!({"op":"read","session":u64::MAX}))["error"]["code"],
        "session_closed"
    );
    assert_eq!(release(u64::MAX), 2);
    assert_eq!(
        invoke(json!({"op":"open","path":"relative.db","account":"test","actor":"self"}))["error"]
            ["code"],
        "invalid_path"
    );
}

#[test]
fn text_draft_bridge_preserves_opaque_metadata_and_large_numbers() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let account = AccountId::new("synthetic").unwrap();
    let actor = ActorId::new("self").unwrap();
    let mut repository = FeedRepository::open(
        SqliteStore::open(fixture.database()).unwrap(),
        account,
        actor,
    )
    .unwrap();
    let mut draft = PostDraft::new(
        PostId::new("draft-one").unwrap(),
        PostContent::text("before"),
    );
    let opaque: Value = serde_json::from_str(
        r#"{"timestamp":123456789012345678901234567890,"nested":["kept",42]}"#,
    )
    .unwrap();
    draft
        .extensions
        .insert("unknown_draft".into(), opaque.clone());
    draft
        .content
        .extensions
        .insert("unknown_content".into(), opaque.clone());
    repository
        .transaction(|state| state.save_post_draft(0, Some(draft)))
        .unwrap();
    drop(repository);
    let session = fixture.open();
    let result = invoke(
        json!({"op":"save_text_draft", "session":session, "expected_revision":1,
        "expected_draft_revision":1, "id":"draft-one", "text":"after"}),
    );
    assert_eq!(result["ok"], true, "{result}");
    assert_eq!(invoke(json!({"op":"close", "session":session}))["ok"], true);
    let reopened = fixture.open();
    let read = invoke(json!({"op":"read", "session":reopened}));
    let draft = &read["result"]["snapshot"]["post_draft"]["draft"];
    assert_eq!(draft["content"]["text"], "after");
    assert_eq!(draft["unknown_draft"], opaque);
    assert_eq!(draft["content"]["unknown_content"], opaque);
    assert_eq!(
        invoke(json!({"op":"close", "session":reopened}))["ok"],
        true
    );
}

#[test]
fn stale_cas_and_post_publish_autosave_are_rejected() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let session = fixture.open();
    let save = json!({"op":"save_text_draft", "session":session, "expected_revision":0,
        "expected_draft_revision":0, "id":"draft-one", "text":"one"});
    assert_eq!(invoke(save.clone())["ok"], true);
    assert_eq!(invoke(save)["error"]["code"], "conflict");
    assert_eq!(
        invoke(
            json!({"op":"publish_draft", "session":session, "expected_revision":1,
        "expected_draft_revision":1, "display_name":"Synthetic", "at_ms":1000})
        )["ok"],
        true
    );
    assert_eq!(
        invoke(
            json!({"op":"save_text_draft", "session":session, "expected_revision":2,
        "expected_draft_revision":1, "id":"draft-one", "text":"late"})
        )["error"]["code"],
        "stale_draft"
    );
    let read = invoke(json!({"op":"read", "session":session}));
    assert_eq!(
        read["result"]["snapshot"]["post_draft"]["draft"],
        Value::Null
    );
    assert_eq!(
        read["result"]["snapshot"]["posts"]["draft-one"]["content"]["text"],
        "one"
    );
    assert_eq!(invoke(json!({"op":"close", "session":session}))["ok"], true);
}

#[test]
fn single_owner_and_write_failure_fence_api_state() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let session = fixture.open();
    assert_eq!(
        invoke(json!({"op":"checkpoint", "session":session}))["ok"],
        true
    );
    let duplicate = invoke(
        json!({"op":"open", "path":fixture.database(), "account":"synthetic", "actor":"self"}),
    );
    assert_eq!(duplicate["error"]["code"], "storage_busy");
    let saved = fixture.0.join("moved.sqlite");
    fs::rename(fixture.database(), &saved).unwrap();
    fs::write(fixture.database(), b"foreign").unwrap();
    let failed = invoke(
        json!({"op":"publish_text", "session":session, "expected_revision":0,
        "id":"should-not-exist", "display_name":"Synthetic", "text":"test", "at_ms":1}),
    );
    assert_eq!(failed["ok"], false);
    assert_eq!(failed["error"]["reload_required"], true);
    assert_eq!(
        invoke(json!({"op":"read", "session":session}))["error"]["code"],
        "reload_required"
    );
    fs::remove_file(fixture.database()).unwrap();
    fs::rename(saved, fixture.database()).unwrap();
    assert_eq!(
        invoke(json!({"op":"reload", "session":session}))["ok"],
        true
    );
    assert!(
        invoke(json!({"op":"read", "session":session}))["result"]["snapshot"]["posts"]
            .as_object()
            .unwrap()
            .is_empty()
    );
    assert_eq!(invoke(json!({"op":"close", "session":session}))["ok"], true);
}

#[test]
fn full_document_api_preserves_identity_and_rejects_cross_protocol_handles() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    use nexus_core::feed::document::{Context, DocumentState};
    let fixture = Fixture::new();
    let context = Context {
        account_id: "аккаунт / café".into(),
        user_id: "owner".into(),
        display_name: "Я".into(),
        roles: vec![],
    };
    let seed = DocumentState::empty(
        context.clone(),
        "7C8BCA93-B726-40B0-89BA-977545A14ADB",
        vec![],
    )
    .unwrap()
    .legacy_json()
    .unwrap();
    let open = json!({"op":"document_open","path":fixture.database(),"context":context,"seed":String::from_utf8(seed).unwrap()});
    let opened = invoke(open.clone());
    assert_eq!(opened["ok"], true, "{opened}");
    let session = opened["result"]["session"].as_u64().unwrap();
    assert_eq!(
        invoke(json!({"op":"read","session":session}))["error"]["code"],
        "session_closed"
    );
    let snapshot =
        invoke(json!({"op":"document_call","session":session,"command":{"op":"snapshot"}}));
    assert_eq!(
        snapshot["result"]["value"]["draft"]["id"],
        "7C8BCA93-B726-40B0-89BA-977545A14ADB"
    );
    let remembered = invoke(
        json!({"op":"document_call","session":session,"command":{"op":"perform","action":{"kind":"remember_search","text":"Rust"}}}),
    );
    assert_eq!(remembered["ok"], true, "{remembered}");
    assert_eq!(
        remembered["result"]["value"]["preferences"]["recentSearches"],
        json!(["Rust"])
    );
    let rejected = invoke(
        json!({"op":"document_call","session":session,"command":{"op":"perform","action":{"kind":"grant_role","userID":"other","role":"administrator"},"ids":{"id":"6EC41ECD-3E66-4A80-A131-F31E08532F9C","auditID":"7A1B9989-9EFD-4A2A-8121-94BD49EF8A61"},"now":1}}),
    );
    assert_eq!(rejected["error"]["code"], "permission_denied");
    assert_eq!(
        invoke(json!({"op":"document_close","session":session}))["ok"],
        true
    );
    assert_eq!(
        invoke(json!({"op":"document_call","session":session,"command":{"op":"snapshot"}}))["error"]
            ["code"],
        "session_closed"
    );
    let reopened = invoke(open);
    assert_eq!(reopened["ok"], true, "{reopened}");
    let session = reopened["result"]["session"].as_u64().unwrap();
    let restored =
        invoke(json!({"op":"document_call","session":session,"command":{"op":"snapshot"}}));
    assert_eq!(
        restored["result"]["value"]["preferences"]["recentSearches"],
        json!(["Rust"])
    );
    assert_eq!(
        invoke(json!({"op":"document_close","session":session}))["ok"],
        true
    );
}

#[test]
fn native_outbox_abi_links_real_history_and_rejects_unverified_delivery() {
    native_outbox_abi_fixture(false);
}

#[test]
fn native_outbox_dispatch_admission_abi_is_exact_strict_and_single_use() {
    native_outbox_abi_fixture(true);
}

fn native_outbox_abi_fixture(dispatch: bool) {
    use nexus_core::storage::native_history::{Change, Chunk, DraftCursor, Manifest};
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let source = "4602B386-39E0-44A4-9B2C-FF22AEE8AF6D";
    let epoch = "AC6810CB-F8F5-49CD-9204-992C22A25278";
    let context = json!({"accountID":"native-outbox","actorID":"self"});
    let h = invoke(
        json!({"op":"messaging_native_history_open","path":fixture.database(),"context":context,"source_id":source,"source_epoch":epoch,"tables":["t11","t4","t7"],"acknowledged_cursor":null}),
    );
    assert_eq!(h["ok"], true, "{h}");
    let history = h["result"]["session"].as_u64().unwrap();
    let open = json!({"op":"messaging_native_outbox_open","path":fixture.0.join("queue.sqlite"),"context":context,"source_id":source,"source_epoch":epoch,"acknowledged_cursor":null});
    let mut omitted = open.clone();
    omitted
        .as_object_mut()
        .unwrap()
        .remove("acknowledged_cursor");
    assert_eq!(invoke(omitted)["ok"], false);
    let o = invoke(open.clone());
    assert_eq!(o["ok"], true, "{o}");
    let outbox = o["result"]["session"].as_u64().unwrap();
    let status: Value = serde_json::from_str(o["result"]["result_json"].as_str().unwrap()).unwrap();
    assert_eq!(status["authority"], "rust-candidate-ledger");
    assert_eq!(status["networkAuthorized"], false);
    let cursor =
        store_result(json!({"op":"messaging_native_history_status","session":history}))["cursor"]
            .clone();
    let zero=store_result(json!({"op":"messaging_native_outbox_prepare","session":outbox,"history_session":history,"expected_cursor":cursor,"expected_draft_cursor":null}))["receipt"].clone();
    store_result(
        json!({"op":"messaging_native_outbox_commit","session":outbox,"receipt_json":zero.to_string()}),
    );
    let draft = DraftCursor {
        source_id: source.into(),
        last_sequence: 0,
        last_event_id: None,
        last_fingerprint: None,
    };
    // namespace=0, message=1, peer=2, timestamp=3. Values preserve native bytes.
    let mut chunk = Chunk {
        manifest: Manifest {
            source_id: source.into(),
            source_epoch: epoch.into(),
            sequence: 1,
            transaction_id: format!("{epoch}:1"),
            kind: "baseline".into(),
            previous_sequence: 0,
            previous_transaction_id: None,
            previous_fingerprint: None,
            tables: vec!["t11".into(), "t4".into(), "t7".into()],
            draft_before: draft.clone(),
            draft_after: draft.clone(),
            chunk_count: 1,
            transaction_fingerprint: "0".repeat(64),
        },
        chunk_index: 0,
        chunk_fingerprint: String::new(),
        changes: vec![
            Change {
                table: "t11".into(),
                key_base64: "AAAAAAAAAAEAAAAAAAAAAg==".into(),
                before_base64: None,
                after_base64: Some(String::new()),
            },
            Change {
                table: "t4".into(),
                key_base64: "AAAAAAAAAAIAAAAAAAAAAQ==".into(),
                before_base64: None,
                after_base64: Some("AAMAAAA=".into()),
            },
            Change {
                table: "t7".into(),
                key_base64: "AAAAAAAAAAIAAAAAAAAAAwAAAAE=".into(),
                before_base64: None,
                after_base64: Some("b3BhcXVlIG1lZGlh".into()),
            },
        ],
    };
    chunk.chunk_fingerprint = chunk.fingerprint();
    chunk.manifest.transaction_fingerprint = chunk
        .manifest
        .fingerprint(&[chunk.chunk_fingerprint.clone()]);
    let cursor=store_result(json!({"op":"messaging_native_history_apply_chunk","session":history,"chunk_json":chunk.to_value().to_string()}))["cursor"].clone();
    if !dispatch {
        let read = store_result(json!({"op":"messaging_native_history_read_begin","session":history,"expected_cursor":cursor,"expected_draft_cursor":draft,
            "tables":[{"table":"t4","keyPolicy":"blob-v1"},{"table":"t7","keyPolicy":"blob-v1"}]}))["readID"].clone();
        let mut page_request = json!({"op":"messaging_native_history_read_query","session":history,
            "read_id":read,"table":"t7","lower":null,"upper":null,"direction":"ascending",
            "after_base64":null,"limit":16,"include_values":true});
        let raw_page = store_result(page_request.clone());
        page_request["include_plain_messages"] = json!(true);
        assert_eq!(
            store_result(page_request.clone()),
            raw_page,
            "opaque history bytes survive optional projection"
        );
        page_request["include_message_layout"] = json!(true);
        assert_eq!(
            invoke(page_request.clone())["ok"],
            false,
            "a page selects one projection"
        );
        page_request["include_plain_messages"] = json!(false);
        assert_eq!(
            store_result(page_request.clone()),
            raw_page,
            "future rows stay raw under the layout contract"
        );
        page_request["table"] = json!("t4");
        assert_eq!(invoke(page_request)["ok"], false);
        let mut request = json!({"op":"messaging_native_history_read_message","session":history,"read_id":read,"id":{"peerID":2,"namespace":0,"id":1}});
        // The fixture deliberately stores an opaque body. A failed preview must
        // leave the same snapshot readable through the lossless default view.
        let mut preview = request.clone();
        preview["view"] = json!("preview");
        assert_eq!(invoke(preview)["ok"], false);
        let found = store_result(request.clone());
        assert_eq!(found["id"], request["id"]);
        assert_eq!(found["cursor"], cursor);
        assert_eq!(found["message"]["timestamp"], 3);
        assert_eq!(
            found["message"]["historyPayloadBase64"],
            chunk.changes[2].after_base64.as_ref().unwrap().as_str()
        );
        request["id"]["peerID"] = json!(3);
        assert!(store_result(request.clone())["message"].is_null());
        request["id"]["namespace"] = json!(i64::MAX);
        assert_eq!(invoke(request)["ok"], false);
        store_result(
            json!({"op":"messaging_native_history_read_end","session":history,"read_id":read}),
        );
    }
    let prepare = json!({"op":"messaging_native_outbox_prepare","session":outbox,"history_session":history,"expected_cursor":cursor,"expected_draft_cursor":draft});
    let receipt = store_result(prepare.clone())["receipt"].clone();
    assert_eq!(receipt["candidateCount"], 1);
    let mut wrong = prepare.clone();
    wrong["history_session"] = json!(outbox);
    assert_eq!(invoke(wrong)["error"]["code"], "session_closed");
    let commit = store_result(
        json!({"op":"messaging_native_outbox_commit","session":outbox,"receipt_json":receipt.to_string()}),
    );
    assert_eq!(commit["queueCount"], 1);
    assert_eq!(commit["replayed"], false);
    let page = store_result(
        json!({"op":"messaging_native_outbox_page","session":outbox,"expected_cursor":receipt,"after_queue_key":null,"limit":1}),
    );
    let candidate = page["records"][0]["candidateID"].clone();
    assert_eq!(
        page["records"][0]["queueKeyBase64"],
        chunk.changes[0].key_base64
    );
    let payload = store_result(
        json!({"op":"messaging_native_outbox_candidate","session":outbox,"candidate_id":candidate}),
    );
    assert_eq!(
        payload["payload"]["native"]["historyPayloadBase64"],
        "b3BhcXVlIG1lZGlh"
    );
    let request = json!({"operationID":"claim","candidateID":candidate,"ownerGeneration":commit["ownerGeneration"],"expectedRevision":page["records"][0]["revision"],"control":{"action":"claim"}});
    let admission = json!({"operationID":"native-initial-start","candidateID":candidate,
        "ownerGeneration":commit["ownerGeneration"], "expectedRevision":page["records"][0]["revision"],
        "expectedCursor":receipt, "native":payload["payload"]["native"]});
    if dispatch {
        let dispatch_call = |command: &Value| json!({"op":"messaging_native_outbox_dispatch_admit","session":outbox,"command_json":command.to_string()});
        for missing in [
            "operationID",
            "candidateID",
            "ownerGeneration",
            "expectedRevision",
            "expectedCursor",
            "native",
        ] {
            let mut invalid = admission.clone();
            invalid.as_object_mut().unwrap().remove(missing);
            assert_eq!(invoke(dispatch_call(&invalid))["ok"], false, "{missing}");
        }
        for field in [
            "queueKeyBase64",
            "queuePayloadBase64",
            "indexKeyBase64",
            "indexPayloadBase64",
            "historyKeyBase64",
            "historyPayloadBase64",
        ] {
            let mut invalid = admission.clone();
            invalid["native"][field] = json!("Y2hhbmdlZA==");
            assert_eq!(
                invoke(dispatch_call(&invalid))["error"]["code"],
                "conflict",
                "{field}"
            );
        }
        for field in ["dispatchAuthorized", "networkAuthorized", "verified"] {
            let mut forged = admission.clone();
            forged[field] = json!(true);
            assert_eq!(
                invoke(dispatch_call(&forged))["error"]["code"],
                "invalid_input"
            );
        }
        let mut invalid = admission.clone();
        invalid["native"]["unverifiedExtra"] = json!(true);
        assert_eq!(
            invoke(dispatch_call(&invalid))["error"]["code"],
            "invalid_input"
        );
        let duplicate = admission.to_string().replacen(
            "\"native\":{",
            "\"native\":{\"queueKeyBase64\":\"duplicate\",",
            1,
        );
        assert_eq!(
            invoke(
                json!({"op":"messaging_native_outbox_dispatch_admit","session":outbox,"command_json":duplicate})
            )["error"]["code"],
            "invalid_input"
        );
        let first = store_result(dispatch_call(&admission));
        assert_eq!(first["dispatchAuthorized"], true);
        assert_eq!(first["networkAuthorized"], false);
        assert_eq!(first["reason"], "admitted");
        assert_eq!(
            first["attempt"]["ownerGeneration"],
            commit["ownerGeneration"]
        );
        let replay = store_result(dispatch_call(&admission));
        assert_eq!(replay["dispatchAuthorized"], false);
        assert_eq!(replay["reason"], "already_admitted");
        assert_eq!(replay["attempt"], first["attempt"]);
        // The generic bookkeeping endpoint must not mint dispatch grants.
        let mut forged = request.clone();
        forged["control"] = json!({"action":"dispatchAdmit", "expected_cursor":receipt, "native_fingerprint":"f".repeat(64)});
        assert_eq!(
            invoke(
                json!({"op":"messaging_native_outbox_control","session":outbox,"command_json":forged.to_string()})
            )["error"]["code"],
            "invalid_input"
        );
    } else {
        let claim = store_result(
            json!({"op":"messaging_native_outbox_control","session":outbox,"command_json":request.to_string()}),
        );
        assert_eq!(claim["current"]["state"], "inFlight");
        assert_eq!(claim["networkAuthorized"], false);
    }
    let mut fake = request.clone();
    fake["control"] = json!({"action":"accepted","verified":true,"serverID":"invented"});
    assert_eq!(
        invoke(
            json!({"op":"messaging_native_outbox_control","session":outbox,"command_json":fake.to_string()})
        )["ok"],
        false
    );
    let duplicate = "{\"operationID\":\"a\",\"operationID\":\"b\"}";
    assert_eq!(
        invoke(
            json!({"op":"messaging_native_outbox_control","session":outbox,"command_json":duplicate})
        )["ok"],
        false
    );
    assert_eq!(
        invoke(json!({"op":"messaging_native_outbox_close","session":outbox}))["ok"],
        true
    );
    let mut reopen = open;
    reopen["acknowledged_cursor"] = receipt;
    let o = invoke(reopen.clone());
    assert_eq!(o["ok"], true, "{o}");
    let outbox = o["result"]["session"].as_u64().unwrap();
    let recovered = store_result(
        json!({"op":"messaging_native_outbox_candidate","session":outbox,"candidate_id":candidate}),
    );
    assert_eq!(recovered["control"]["state"], "awaitingReconciliation");
    if dispatch {
        assert_eq!(
            invoke(
                json!({"op":"messaging_native_outbox_dispatch_admit","session":outbox,"command_json":admission.to_string()})
            )["error"]["code"],
            "stale_attempt"
        );
        let mut after_restart = admission;
        after_restart["operationID"] = json!("restart-must-not-replay");
        after_restart["ownerGeneration"] = recovered["control"]["attempt"]["ownerGeneration"]
            .as_i64()
            .map(|n| json!(n + 1))
            .unwrap();
        after_restart["expectedRevision"] = recovered["control"]["revision"].clone();
        let denied = store_result(
            json!({"op":"messaging_native_outbox_dispatch_admit","session":outbox,"command_json":after_restart.to_string()}),
        );
        assert_eq!(denied["dispatchAuthorized"], false);
        assert_eq!(denied["reason"], "previously_admitted");
        assert_eq!(denied["attempt"], Value::Null);
    }
    invoke(json!({"op":"messaging_native_outbox_close","session":outbox}));
    fs::remove_file(fixture.0.join("queue.sqlite")).unwrap();
    assert_eq!(invoke(reopen)["error"]["code"], "conflict");
    assert!(!fixture.0.join("queue.sqlite").exists());
    invoke(json!({"op":"messaging_native_history_close","session":history}));
}

#[test]
fn feed_server_read_keeps_preferences_scoped_and_rejects_malformed_cursors() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let account = "dd187a63-c2e8-47d7-af4b-431401da291a";
    let preferences = json!({"revision":"2","bookmarks":[]});
    let read = |account: &str, operation: Value, body: Value| {
        invoke(json!({"op":"feed_server_read","account":account,"read":operation,"body":body}))
    };
    let reply = read(account, json!({"kind":"preferences"}), preferences.clone());
    assert_eq!(reply["ok"], true);
    assert_eq!(reply["result"]["body"], preferences);
    assert!(reply["result"]["binding"].is_null());
    let invalid = read("simulator", json!({"kind":"preferences"}), preferences);
    assert_eq!(invalid["error"]["code"], "feed_invalid");
    let page = json!({"feed_session_id":account,"items":[],"next_cursor":null,
        "query_fingerprint":"h","snapshot_watermark":"w","window_limit_reached":false});
    let invalid = read(
        account,
        json!({"kind":"page","query":{},"limit":5,"requested_cursor":"unbound","previous":null}),
        page,
    );
    assert_eq!(invalid["error"]["code"], "feed_invalid");
    assert!(invalid.get("result").is_none());
}

#[test]
fn server_feed_interaction_restart_has_only_a_receipt_lookup_after_claim() {
    let intent = json!({"account":"10000000-0000-4000-8000-000000000001","post":"20000000-0000-4000-8000-000000000001",
        "operation":"feed:30000000-0000-4000-8000-000000000001","change":{"kind":"bookmark","enabled":true}});
    let call = |action: Value, state: Value| {
        invoke(
            json!({"op":"feed_server_interaction","intent":intent,"previous":state,"activity":action}),
        )
    };
    let staged = call(json!({"kind":"stage"}), Value::Null);
    let claimed = call(
        json!({"kind":"claim","attempt":"40000000-0000-4000-8000-000000000001"}),
        staged["result"]["state"].clone(),
    );
    assert_eq!(
        claimed["result"]["effect"]["body"]["command"],
        "bookmark.set"
    );
    assert_eq!(
        claimed["result"]["effect"]["body"]["operation_id"],
        intent["operation"]
    );
    let recovered = call(
        json!({"kind":"inspect"}),
        claimed["result"]["state"].clone(),
    );
    assert_eq!(recovered["result"]["effect"], json!({"kind":"lookup"}));
}

#[test]
fn comment_publication_recovers_the_server_id_and_only_then_returns_a_draft_guard() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let account = "10000000-0000-4000-8000-000000000001";
    let post = "20000000-0000-4000-8000-000000000002";
    let operation = "feed:30000000-0000-4000-8000-000000000003";
    let attempt = "40000000-0000-4000-8000-000000000004";
    let draft = "50000000-0000-4000-8000-000000000005";
    let revision = "60000000-0000-4000-8000-000000000006";
    let comment = "70000000-0000-4000-8000-000000000007";
    let intent = json!({"account":account,"post":post,"operation":operation,"change":{
        "kind":"publish_comment","draft_id":draft,"draft_revision":revision,"body":{"text":"Привет! 👋"}}});
    let run = |previous: &Value, activity: Value| {
        let reply = invoke(
            json!({"op":"feed_server_interaction","intent":intent,"previous":previous,"activity":activity}),
        );
        assert_eq!(reply["ok"], true, "{reply}");
        reply["result"].clone()
    };
    let staged = run(&Value::Null, json!({"kind":"stage"}));
    let claimed = run(&staged["state"], json!({"kind":"claim","attempt":attempt}));
    let body = &claimed["effect"]["body"];
    assert_eq!(body["command"], "comment.publish");
    assert_eq!(body["body"]["text"], "Привет! 👋");
    assert!(body.get("draft_id").is_none() && body.get("draft_revision").is_none());
    assert_eq!(
        run(&claimed["state"], json!({"kind":"claim","attempt":attempt}))["effect"]["kind"],
        "lookup"
    );
    let historical = json!({"schema_version":2,"operation_id":operation,"status":"accepted",
        "terminal_receipt_found":true,"refetch_required":true,"reason":"retained_receipt","references":{}});
    let unlocated = run(
        &claimed["state"],
        json!({"kind":"lookup","status":200,"body":historical.to_string()}),
    );
    assert_eq!(unlocated["effect"], json!({"kind":"accepted_unlocated"}));
    let receipt = json!({"operation_id":operation,"status":"accepted","result":{
        "record_type":"comment","post_id":post,"id":comment,"revision":"1"}});
    let located = run(
        &unlocated["state"],
        json!({"kind":"reply","attempt":attempt,"status":200,"body":receipt.to_string()}),
    );
    assert_eq!(
        located["effect"],
        json!({"kind":"refetch_comment","comment":comment})
    );
    let canonical = json!({"post_id":post,"comment_id":comment,"revision":"1","author":{"actor_id":account,"display_name":"Author"},
        "body":{"text":"Привет! 👋"},"media":[],"voice":null,"sticker":null,"reply_to_comment_id":null,"quote":null,
        "created_at":"2026-10-28T15:00:00Z","edited_at":null,"deleted_at":null,"moderation_state":"visible",
        "reactions":{},"selected_reaction":null,"allowed_actions":[]});
    let settled = run(
        &located["state"],
        json!({"kind":"confirm_comment","status":200,"post":post,"comment":comment,"body":canonical.to_string()}),
    );
    assert_eq!(
        settled["effect"],
        json!({"kind":"settled_comment","comment":comment,"outcome":"published",
        "clear_draft_if":{"account":account,"post":post,"draft_id":draft,"draft_revision":revision}})
    );
}

#[test]
fn personal_post_publication_reconciles_via_the_c_abi_and_keeps_unlocated_drafts() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let account = "10000000-0000-4000-8000-000000000001";
    let operation = "feed:30000000-0000-4000-8000-000000000003";
    let attempt = "40000000-0000-4000-8000-000000000004";
    let draft = "50000000-0000-4000-8000-000000000005";
    let revision = "60000000-0000-4000-8000-000000000006";
    let allocated = "70000000-0000-4000-8000-000000000007";
    let title = "Заголовок 👋";
    let intent = json!({"account":account,"operation":operation,"change":{
        "kind":"publish_post","draft_id":draft,"draft_revision":revision,"post_kind":"text","category":"life",
        "title":title,"body":{"text":""},"tags":["место"]}});
    let run = |previous: &Value, activity: Value| {
        let reply = crate::abi_test_support::call(
            json!({"op":"feed_server_interaction","intent":intent,"previous":previous,"activity":activity}),
        );
        assert_eq!(reply["ok"], true, "{reply}");
        reply["result"].clone()
    };
    let staged = run(&Value::Null, json!({"kind":"stage"}));
    let claimed = run(&staged["state"], json!({"kind":"claim","attempt":attempt}));
    let wire = json!({"operation_id":operation,"command":"post.publish","kind":"text","category":"life",
                    "title":title,"body":{"text":"","encoding_version":1,"entities":[]},"tags":["место"]});
    assert_eq!(claimed["effect"], json!({"kind":"post","body":wire}));
    assert_eq!(
        run(&claimed["state"], json!({"kind":"inspect"}))["effect"],
        json!({"kind":"lookup"})
    );
    let ledger = json!({"schema_version":2,"operation_id":operation,"status":"accepted",
        "terminal_receipt_found":true,"refetch_required":true,"reason":"retained_receipt","references":{}});
    let unlocated = run(
        &claimed["state"],
        json!({"kind":"lookup","status":200,"body":ledger.to_string()}),
    );
    assert_eq!(
        run(
            &unlocated["state"],
            json!({"kind":"claim","attempt":attempt})
        )["effect"],
        json!({"kind":"accepted_unlocated"})
    );
    let receipt = json!({"operation_id":operation,"status":"accepted","result":{"record_type":"post",
        "id":allocated,"post_id":allocated,"revision":"1"}});
    let found = run(
        &unlocated["state"],
        json!({"kind":"reply","attempt":attempt,"status":200,"body":receipt.to_string()}),
    );
    assert_eq!(
        found["effect"],
        json!({"kind":"refetch_post","post":allocated})
    );
    let denied = run(
        &found["state"],
        json!({"kind":"confirm_post","post":allocated,"status":403,"body":""}),
    );
    assert_eq!(denied["state"], found["state"]);
    assert_eq!(
        denied["effect"],
        json!({"kind":"post_access_denied","post":allocated})
    );
    let row = json!({"post_id":allocated,"revision":"1","kind":"text","category":"life","author":{"actor_id":account,"display_name":"Author"},
                    "community_id":null,"title":title,"body":{"text":""},"tags":["место"],"media":[],"poll":null,
                    "created_at":"2026-10-28T15:00:00Z","edited_at":null,"deleted_at":null,"moderation_state":"visible",
                    "accepted_answer_id":null,"is_curator_pick":false,"counters":{"revision":"1","comments":"0","reactions":{}},"viewer":{}});
    let done = run(
        &denied["state"],
        json!({"kind":"confirm_post","post":allocated,"status":200,"body":row.to_string()}),
    );
    assert_eq!(
        done["effect"],
        json!({"kind":"settled_post","post":allocated,"outcome":"published",
        "clear_draft_if":{"account":account,"draft_id":draft,"draft_revision":revision}})
    );
}

#[test]
fn app_cache_cursor_uses_the_oldest_displayed_sql_tuple_through_the_exported_abi() {
    let _guard = TEST_REGISTRY.lock().unwrap();
    let key = |id| json!({"sequence":null,"created_bits":"3ff0000000000001","stable_id":id});
    let command = |scope, before: Value, keys: Value| {
        json!({"op":"app_chat_history_page","account":"sender","chat":scope,
        "before":before,"limit":1,"keys":keys})
    };
    let page = crate::abi_test_support::call(command(
        "group",
        Value::Null,
        json!([key("é"), key("e\u{301}")]),
    ));
    assert_eq!(page["ok"], true);
    let cursor = &page["result"]["next"];
    assert_eq!(cursor["key"], key("é"));
    let end =
        crate::abi_test_support::call(command("group", cursor.clone(), json!([key("e\u{301}")])));
    assert_eq!(end["result"], json!({"take":1,"next":null}));
    let foreign = crate::abi_test_support::call(command("other", cursor.clone(), json!([])));
    assert_eq!(foreign["error"]["code"], "invalid_history_page");
}
