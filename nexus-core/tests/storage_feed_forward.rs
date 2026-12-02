//! Reopen the real journal for each command, as after process termination.
use nexus_core::storage::feed_forward_journal::{Error, execute};
use rusqlite::{Connection, params};
use serde_json::{Value, json};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

const OWNER: &str = "10000000-0000-4000-8000-000000000001";
const OTHER: &str = "10000000-0000-4000-8000-000000000002";
const POST: &str = "20000000-0000-4000-8000-000000000001";
const MESSAGE: &str = "30000000-0000-4000-8000-000000000001";
const BATCH: &str = "40000000-0000-4000-8000-000000000001";
const SECOND: &str = "40000000-0000-4000-8000-000000000002";
const ATTEMPT: &str = "50000000-0000-4000-8000-000000000001";
const CAPTION: &str = "  От меня ✉️ e\u{301}  ";

struct Fixture(PathBuf);
impl Fixture {
    fn new() -> Self {
        let base = PathBuf::from("target/feed-forward-fixtures");
        fs::create_dir_all(&base).unwrap();
        static NEXT: AtomicU64 = AtomicU64::new(0);
        loop {
            let number = NEXT.fetch_add(1, Ordering::Relaxed);
            let dir = base.join(format!("{}-{number}", std::process::id()));
            match fs::create_dir(&dir) {
                Ok(()) => return Self(fs::canonicalize(dir).unwrap()),
                Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(error) => panic!("Could not create forwarding fixture: {error}"),
            }
        }
    }
    fn run(&self, user: &str, action: Value) -> Result<Value, Error> {
        execute(
            &self.0.join("forwards.sqlite"),
            user,
            serde_json::from_value(action).unwrap(),
        )
    }
    fn ok(&self, action: Value) -> Value {
        self.run(OWNER, action).unwrap()
    }
    fn advance(&self, row: &Value, activity: Value) -> Value {
        self.ok(advance(row, activity))
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap();
    }
}

fn intent(index: u8) -> Value {
    let chat = format!("60000000-0000-4000-8000-{index:012x}");
    let client = format!("70000000-0000-4000-8000-{index:012x}");
    let op = format!("feed:80000000-0000-4000-8000-{index:012x}");
    json!({"operation":op,"post":POST,"account":OWNER,
           "change":{"kind":"forward","chat":chat,"client":client,
           "source":{"kind":"feed_post","expected_revision":"19"},"commentary":CAPTION}})
}
fn stage(id: &str, intents: &[Value]) -> Value {
    json!({"op":"stage","batch":id,"intents":intents})
}
fn advance(row: &Value, activity: Value) -> Value {
    json!({"op":"advance","batch":BATCH,"operation":row["operation"],"expected_state":row["state"],"activity":activity})
}
fn pending(after: &Value, limit: u8) -> Value {
    json!({"op":"pending","after":after,"limit":limit})
}
fn claim() -> Value {
    json!({"kind":"claim","attempt":ATTEMPT})
}
fn reply(body: Value) -> Value {
    json!({"kind":"reply","attempt":ATTEMPT,"status":200,"body":body.to_string()})
}

#[test]
fn separate_receipts_survive_reopen_and_compaction_never_resends() {
    let file = Fixture::new();
    let inputs = [intent(2), intent(1)];
    let stage_batch = stage(BATCH, &inputs);
    let initial = file.ok(stage_batch.clone());
    assert_eq!(initial, file.ok(stage_batch.clone()));
    let first = &initial["rows"][0];
    let second = &initial["rows"][1];
    let page = file.ok(pending(&Value::Null, 1));
    assert_eq!(page["rows"][0]["row"], *second);
    assert_eq!(
        file.ok(pending(&second["operation"], 1))["rows"][0]["row"],
        *first
    );
    let ack = json!({"op":"acknowledge","batch":BATCH});
    assert!(matches!(file.run(OWNER, ack.clone()), Err(Error::Conflict)));

    let claimed = file.advance(first, claim());
    assert_eq!(claimed["effect"]["kind"], "post_forward");
    assert_eq!(claimed["effect"]["body"]["commentary"], CAPTION);
    assert!(matches!(
        file.run(OWNER, advance(first, claim())),
        Err(Error::Conflict)
    ));
    let resumed = file.advance(&claimed["row"], claim());
    assert_eq!(resumed["effect"]["kind"], "lookup");
    let other_claim = file.advance(second, claim());
    let rejected = file.advance(&other_claim["row"], reply(json!({"operation_id":second["operation"],"status":"rejected","error":{"code":"e2ee_required"}})));
    assert_eq!(rejected["row"]["outcome"]["kind"], "rejected");
    assert_eq!(
        file.ok(pending(&Value::Null, 10))["rows"]
            .as_array()
            .unwrap()
            .len(),
        1
    );

    let inbox = || file.ok(json!({"op":"inbox","limit":1}))["batches"][0]["rows"].clone();
    assert_eq!(inbox()[0]["phase"], "lookup");
    assert_eq!(inbox()[1]["phase"], "rejected");
    let accepted_without_reference = json!({"schema_version":2,"operation_id":first["operation"],"status":"accepted",
        "terminal_receipt_found":true,"refetch_required":true,"reason":"retained_receipt","references":{}});
    let unknown = file.advance(
        &claimed["row"],
        json!({"kind":"lookup","status":200,"body":accepted_without_reference.to_string()}),
    );
    assert_eq!(inbox()[0]["phase"], "accepted_unlocated");
    let receipt = json!({"operation_id":first["operation"],"status":"accepted","result":{
        "record_type":"message","id":MESSAGE,"chat_id":first["chat"],"post_id":POST,"revision":"1","refetch_required":true}});
    let located = file.advance(&unknown["row"], reply(receipt));
    assert_eq!(inbox()[0]["phase"], "refetch_forward");
    assert_eq!(located["effect"]["kind"], "refetch_forward");
    let window = json!({"chat_id":first["chat"],"target_message_id":MESSAGE,
        "messages":[{"id":MESSAGE,"chat_id":first["chat"],"client_temp_id":first["client"],"sender_id":OWNER,
                     "is_e2ee":false,"is_deleted":false,"is_forwarded":true,"status":"sent"}],"has_older":false,"has_newer":false});
    let confirmed = file.advance(&located["row"],json!({"kind":"confirm_forward","chat":first["chat"],"message":MESSAGE,"status":200,"body":window.to_string()}));
    assert_eq!(confirmed["effect"]["kind"], "settled_forward");
    assert_eq!(file.ok(pending(&Value::Null, 10))["rows"], json!([]));
    let source = json!({"op":"source","post":POST,"comment":null});
    let inbox = json!({"op":"inbox","limit":1});
    let still_current = file.ok(source.clone());
    assert_eq!(still_current["batch_id"], BATCH);
    assert_eq!(
        still_current["batch"]["rows"][0]["outcome"]["message"],
        MESSAGE
    );
    let summary = file.ok(inbox.clone());
    assert_eq!(summary["batches"][0]["batch_id"], BATCH);
    assert_eq!(summary["batches"][0]["rows"][0]["phase"], "settled_forward");
    assert_eq!(
        summary["batches"][0]["rows"][1]["outcome"]["kind"],
        "rejected"
    );
    assert!(!summary.to_string().contains(POST));
    assert!(!summary.to_string().contains(CAPTION));
    assert!(matches!(
        file.run(OWNER, stage(SECOND, &[intent(5)])),
        Err(Error::Conflict)
    ));
    let compact = file.ok(ack.clone());
    assert_eq!(
        file.ok(source.clone()),
        json!({"batch_id":null,"batch":null})
    );
    assert_eq!(file.ok(inbox), json!({"batches":[]}));

    assert_eq!(
        compact["rows"][0]["outcome"],
        json!({"kind":"created","message":MESSAGE})
    );
    assert_eq!(compact["rows"][1]["outcome"], json!({"kind":"rejected"}));
    assert_eq!(compact["acknowledged"], true);
    assert!(!compact.to_string().contains(CAPTION));
    assert!(!compact.to_string().contains(POST));
    assert_eq!(file.ok(ack), compact);
    assert_eq!(file.ok(stage_batch), compact);
    assert!(matches!(
        file.run(OWNER, stage(SECOND, &inputs)),
        Err(Error::Conflict)
    ));
    let fresh = stage(SECOND, &[intent(9)]);
    assert_eq!(file.ok(fresh)["acknowledged"], false);
    file.ok(json!({"op":"acknowledge","batch":BATCH}));
    assert_eq!(file.ok(source)["batch_id"], SECOND);
}

#[test]
fn second_recipient_collision_rolls_back_first_and_conflicting_replay_preserves_source() {
    let file = Fixture::new();
    let first = intent(1);
    let original = file.ok(stage(BATCH, std::slice::from_ref(&first)));
    let mut changed = first.clone();
    changed["change"]["commentary"] = json!("Edited in another window");
    assert!(matches!(
        file.run(OWNER, stage(BATCH, &[changed])),
        Err(Error::Conflict)
    ));
    let comment_intent = |n| {
        let mut i = intent(n);
        i["change"]["source"] =
            json!({"kind":"feed_comment","comment_id":OTHER,"expected_revision":"2"});
        i
    };
    let mut reused = comment_intent(3);
    reused["change"]["client"] = first["change"]["client"].clone();
    assert!(matches!(
        file.run(OWNER, stage(SECOND, &[comment_intent(2), reused])),
        Err(Error::Conflict)
    ));
    assert_eq!(
        file.ok(json!({"op":"batch","batch":SECOND}))["batch"],
        Value::Null
    );
    assert_eq!(
        file.ok(pending(&Value::Null, 10))["rows"][0]["row"],
        original["rows"][0]
    );
    assert_eq!(
        file.ok(stage(SECOND, &[comment_intent(2)]))["rows"][0]["operation"],
        intent(2)["operation"]
    );
    assert_eq!(
        file.ok(json!({"op":"source","post":POST,"comment":OTHER}))["batch_id"],
        SECOND
    );
    assert_eq!(
        file.ok(json!({"op":"inbox","limit":1,"after":BATCH}))["batches"][0]["batch_id"],
        SECOND
    );
    assert_eq!(
        file.ok(json!({"op":"inbox","limit":1,"after":SECOND}))["batches"],
        json!([])
    );
    assert!(matches!(
        file.run(OTHER, pending(&Value::Null, 10)),
        Err(Error::WrongAccount)
    ));
    assert!(matches!(
        file.run(OTHER, json!({"op":"batch","batch":BATCH})),
        Err(Error::WrongAccount)
    ));
}

#[test]
fn missing_owner_fails_closed_and_an_empty_read_never_claims_another_accounts_file() {
    let file = Fixture::new();
    assert_eq!(
        file.run(OTHER, pending(&Value::Null, 1)).unwrap()["rows"],
        json!([])
    );
    file.ok(stage(BATCH, &[intent(1)]));
    let db = Connection::open(file.0.join("forwards.sqlite")).unwrap();
    assert_eq!(
        db.execute(
            "DELETE FROM snapshots WHERE account=?1 AND namespace='owner'",
            ["nexus-feed-forwards-v1"]
        )
        .unwrap(),
        1
    );
    drop(db);
    for command in [
        stage(SECOND, &[intent(2)]),
        pending(&Value::Null, 10),
        json!({"op":"batch","batch":BATCH}),
    ] {
        assert!(matches!(file.run(OTHER, command), Err(Error::Corrupt)));
    }
}

#[test]
fn corrupt_recovered_state_never_authorizes_a_new_command() {
    let file = Fixture::new();
    let mut b = file.ok(stage(BATCH, &[intent(1)]));
    b["rows"][0]["outcome"] = json!({"kind":"created","message":"forged"});
    b["rows"][0]["state"] = Value::Null;
    b["rows"][0]["intent"] = Value::Null;
    b["acknowledged"] = json!(true);
    let db = Connection::open(file.0.join("forwards.sqlite")).unwrap();
    let write = |v: &Value| {
        db.execute(
            "UPDATE snapshots SET payload=?1 WHERE namespace=?2",
            params![serde_json::to_vec(v).unwrap(), format!("batch.{BATCH}")],
        )
        .unwrap()
    };
    assert_eq!(write(&b), 1);
    let retrieve = json!({"op":"batch","batch":BATCH});
    assert!(matches!(
        file.run(OWNER, retrieve.clone()),
        Err(Error::Corrupt)
    ));
    b["rows"][0]["outcome"] = json!({"kind":"created","message":MESSAGE});
    b["digest"] = json!("wrong");
    assert_eq!(write(&b), 1);
    assert!(matches!(file.run(OWNER, retrieve), Err(Error::Corrupt)));
}

#[test]
fn two_sheets_sending_the_same_source_commit_one_set_of_recipient_identifiers() {
    let file = Fixture::new();
    let source = json!({"op":"source","post":POST,"comment":null});
    assert!(file.ok(source.clone())["batch_id"].is_null());
    let ready = std::sync::Barrier::new(2);
    let submit = |batch, n| {
        ready.wait();
        file.run(OWNER, stage(batch, &[intent(n)])).is_ok()
    };
    let (a, b) = std::thread::scope(|s| {
        let a = s.spawn(|| submit(BATCH, 1));
        let b = s.spawn(|| submit(SECOND, 2));
        (a.join().unwrap(), b.join().unwrap())
    });
    assert_ne!(a, b);
    let (winner, loser, n) = if a {
        (BATCH, SECOND, 2)
    } else {
        (SECOND, BATCH, 1)
    };
    assert!(matches!(
        file.run(OWNER, stage(loser, &[intent(n)])),
        Err(Error::Conflict)
    ));
    assert_eq!(file.ok(source)["batch_id"], winner);
    assert_eq!(
        file.ok(pending(&Value::Null, 100))["rows"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        file.ok(json!({"op":"inbox","limit":100}))["batches"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
}

#[test]
fn cancel_during_rate_limit_closes_only_definitely_unsent_chats_and_keeps_results_until_seen() {
    let file = Fixture::new();
    let staged = file.ok(stage(BATCH, &[intent(1), intent(2), intent(3)]));
    let rows = &staged["rows"];
    assert_eq!(
        file.ok(json!({"op":"inbox","limit":1}))["batches"][0]["rows"][0]["phase"],
        "ready"
    );
    let tried = file.advance(&rows[0], claim());
    let refused = file.advance(
        &tried["row"],
        json!({"kind":"reply","attempt":ATTEMPT,"status":429,"body":"","retry_not_before_ms":2000}),
    );
    assert_eq!(refused["effect"]["kind"], "ready");
    let uncertain = file.advance(&rows[2], claim());
    let action = json!({"op":"cancel_ready","batch":BATCH});
    let cancelled = file.ok(action.clone());
    assert_eq!(file.ok(action), cancelled);
    let after = &cancelled["batch"]["rows"];
    for i in [0, 1] {
        assert_eq!(after[i]["outcome"], json!({"kind":"cancelled"}));
        assert!(matches!(
            file.run(OWNER, advance(&after[i], claim())),
            Err(Error::Conflict)
        ));
    }
    assert_eq!(after[2], uncertain["row"]);
    assert_eq!(
        file.ok(json!({"op":"inbox","limit":1}))["batches"][0]["rows"][0]["phase"],
        "cancelled"
    );
    let pending = file.ok(pending(&Value::Null, 10));
    assert_eq!(pending["rows"].as_array().unwrap().len(), 1);
    assert_eq!(pending["rows"][0]["row"]["operation"], rows[2]["operation"]);
    assert_eq!(file.advance(&after[2], claim())["effect"]["kind"], "lookup");
    file.advance(&after[2],reply(json!({"operation_id":rows[2]["operation"],"status":"rejected","error":{"code":"access_denied"}})));
    let compact = file.ok(json!({"op":"acknowledge","batch":BATCH}));
    assert_eq!(compact["rows"][0]["outcome"], json!({"kind":"cancelled"}));
    assert!(compact["rows"][0]["intent"].is_null());
    assert_eq!(
        file.ok(json!({"op":"source","post":POST,"comment":null}))["batch_id"],
        Value::Null
    );
}
