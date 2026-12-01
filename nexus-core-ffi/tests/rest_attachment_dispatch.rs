use nexus_core_ffi::{
    nexus_bridge_call, nexus_bridge_response_copy, nexus_bridge_response_release,
    nexus_bridge_response_size,
};
use serde_json::{Value, json};

fn call(command: Value) -> Value {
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
