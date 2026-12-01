use nexus_core_ffi::{
    nexus_bridge_call, nexus_bridge_response_copy, nexus_bridge_response_release,
    nexus_bridge_response_size,
};
use serde_json::{Value, json};

fn invoke(command: Value) -> Value {
    let request = serde_json::to_vec(&json!({"version":1,"command":command})).unwrap();
    // SAFETY: the request is immutable and alive for the entire call.
    let response = unsafe { nexus_bridge_call(request.as_ptr(), request.len()) };
    assert_ne!(response, 0);
    let len = nexus_bridge_response_size(response);
    assert!((1..=16_384).contains(&len));
    let mut buffer = vec![0; len];
    // SAFETY: this buffer owns len writable bytes for the entire copy.
    assert_eq!(
        unsafe { nexus_bridge_response_copy(response, buffer.as_mut_ptr(), len) },
        0
    );
    assert_eq!(nexus_bridge_response_release(response), 0);
    serde_json::from_slice(&buffer).unwrap()
}

#[test]
fn personal_post_publication_reconciles_via_the_c_abi_and_keeps_unlocated_drafts() {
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
        let reply = invoke(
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
