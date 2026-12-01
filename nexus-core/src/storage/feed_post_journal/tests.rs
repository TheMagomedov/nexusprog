use super::*;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
static SERIAL: AtomicU64 = AtomicU64::new(0);
const ACCOUNT: &str = "10000000-0000-4000-8000-000000000001";
const OTHER: &str = "20000000-0000-4000-8000-000000000002";
const DRAFT: &str = "30000000-0000-4000-8000-000000000003";
const REV: &str = "40000000-0000-4000-8000-000000000004";
const SAVED: &str = "50000000-0000-4000-8000-000000000005";
const NEXT: &str = "60000000-0000-4000-8000-000000000006";
const POST: &str = "70000000-0000-4000-8000-000000000007";
const OP: &str = "feed:80000000-0000-4000-8000-000000000008";
const TEXT: &str = "  👩‍🚀 e\u{301}  ";

struct File(PathBuf);
impl File {
    fn new() -> Self {
        let fixtures = Path::new("target/feed-post-journal-fixtures");
        std::fs::create_dir_all(fixtures).unwrap();
        let base = std::fs::canonicalize(fixtures).unwrap();
        loop {
            let path = base.join(SERIAL.fetch_add(1, Ordering::Relaxed).to_string());
            match std::fs::create_dir(&path) {
                Ok(()) => return Self(path),
                Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(error) => panic!("Could not create journal test directory: {error}"),
            }
        }
    }
    fn run(&self, account: &str, action: Value) -> Result<Value> {
        execute(
            &self.0.join("posts.sqlite"),
            account,
            serde_json::from_value(action).unwrap(),
        )
    }
    fn ok(&self, action: Value) -> Value {
        self.run(ACCOUNT, action).unwrap()
    }
    fn editor(&self) -> Value {
        self.ok(json!({"op":"open","new_id":DRAFT,"new_revision":REV}))
    }
    fn save(&self) -> Value {
        self.editor();
        self.ok(json!({"op":"save","id":DRAFT,"revision":REV,"new_revision":SAVED,"payload":payload(DRAFT,TEXT).to_string()}))
    }
    fn advance(&self, state: &Value, action: Value) -> Value {
        self.ok(advance(state, action))
    }
}
impl Drop for File {
    fn drop(&mut self) {
        std::fs::remove_dir_all(&self.0).unwrap();
    }
}
fn payload(id: &str, text: &str) -> Value {
    json!({"id":id,"kind":"text","category":"life","title":"Title","body":text,"tags":["A","b"],"media":[]})
}
fn intent() -> Value {
    json!({"operation":OP,"account":ACCOUNT,"change":{"kind":"publish_post","draft_id":DRAFT,"draft_revision":SAVED,"post_kind":"text","title":"Title","category":"life","body":{"text":TEXT,"entities":[]},"tags":["A","b"]}})
}
fn stage() -> Value {
    json!({"op":"stage","intent":intent()})
}
fn advance(row: &Value, action: Value) -> Value {
    json!({"op":"advance","operation":OP,"expected_state":row["state"],"new_id":NEXT,"new_revision":REV,"activity":action})
}
fn claim() -> Value {
    json!({"kind":"claim","attempt":OTHER,"now_ms":100})
}
fn direct() -> Value {
    json!({"kind":"reply","attempt":OTHER,"status":200,"body":json!({"operation_id":OP,"status":"accepted","result":{"record_type":"post","id":POST,"revision":"7"}}).to_string()})
}
fn confirm() -> Value {
    let body = json!({"post_id":POST,"revision":"7","kind":"text","author":{"actor_id":ACCOUNT,"display_name":"Author"},"community_id":null,
"category":"life","title":"Title","body":{"text":TEXT,"entities":[]},"tags":["A","b"],"media":[],"poll":null,"created_at":"2026-10-28T15:00:00Z",
"edited_at":null,"deleted_at":null,"moderation_state":"visible","accepted_answer_id":null,"is_curator_pick":false,
"counters":{"revision":"7","comments":"0","reactions":{}},"viewer":{"reaction":null,"saved":false}});
    json!({"kind":"confirm_post","post":POST,"status":200,"body":body.to_string()})
}

#[test]
fn ack_from_previous_process_cannot_clear_newer_editor_or_issue_a_second_post() {
    let file = File::new();
    file.save();
    let staged = file.ok(stage());
    let mut second = stage();
    second["intent"]["operation"] = json!(format!("feed:{OTHER}"));
    assert_eq!(staged, file.ok(second));
    let unknown = file.advance(&staged["row"], claim());
    assert_eq!(unknown["effect"]["kind"], "post");
    assert!(unknown["effect"]["body"].get("post_id").is_none());
    assert!(matches!(
        file.run(ACCOUNT, advance(&staged["row"], claim())),
        Err(Error::Conflict)
    ));
    let found = file.ok(json!({"op":"find","operation":OP}));
    assert_eq!(found["row"], unknown["row"]);
    assert_eq!(
        file.advance(&found["row"], claim())["effect"]["kind"],
        "lookup"
    );
    let fork = file.ok(
        json!({"op":"save","id":DRAFT,"revision":SAVED,"new_id":OTHER,"new_revision":NEXT,
        "payload":payload(OTHER,"my second post").to_string()}),
    );
    assert!(fork["row"].is_null());
    let unlocated=file.advance(&found["row"],json!({"kind":"lookup","status":200,"body":json!({"schema_version":2,
        "operation_id":OP,"status":"accepted","terminal_receipt_found":true,"refetch_required":true,"reason":"retained_receipt","references":{}}).to_string()}));
    assert_eq!(unlocated["effect"]["kind"], "accepted_unlocated");
    let known = file.advance(&unlocated["row"], direct());
    assert_eq!(known["effect"]["post"], POST);
    let completed = file.advance(&known["row"], confirm());
    assert_eq!(completed["effect"]["outcome"], "published");
    assert!(completed["row"].is_null());
    assert_eq!(file.editor(), fork);
    assert!(
        file.ok(json!({"op":"pending","limit":4}))["rows"]
            .as_array()
            .unwrap()
            .is_empty()
    );
}

#[test]
fn full_intent_and_edit_revision_must_match_before_a_command_can_be_staged() {
    let file = File::new();
    file.save();
    for (field, val) in [
        ("post_kind", json!("question")),
        ("category", json!("design")),
        ("title", json!("other")),
        ("body", json!({"text":TEXT.replace("e\u{301}", "é")})),
        ("tags", json!(["b", "A"])),
    ] {
        let mut changed = stage();
        changed["intent"]["change"][field] = val;
        assert!(matches!(file.run(ACCOUNT, changed), Err(Error::Conflict)));
    }
    let staged = file.ok(stage());
    let same=file.run(ACCOUNT,json!({"op":"save","id":DRAFT,"revision":SAVED,"new_id":OTHER,"new_revision":NEXT,"payload":payload(OTHER,TEXT).to_string()}));
    assert!(matches!(same, Err(Error::Conflict)));
    assert!(matches!(
        file.run(OTHER, json!({"op":"find","operation":OP})),
        Err(Error::WrongAccount)
    ));
    let claimed = file.advance(&staged["row"], claim());
    let known = file.advance(&claimed["row"], direct());
    let terminal = file.advance(&known["row"], confirm());
    assert_eq!(terminal["effect"]["outcome"], "published");
    assert!(file.editor()["draft"]["payload"].is_null());
    assert_ne!(file.editor()["draft"]["id"], DRAFT);
    assert!(matches!(file.run(ACCOUNT, stage()), Err(Error::Conflict)));
}
