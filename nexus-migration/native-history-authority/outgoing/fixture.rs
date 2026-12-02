//! Private temporary executable built by run.py. Stages supplied history rows in
//! a fresh repository and reads back the same committed page used by the app.
use nexus_core::messaging::draft::DraftContext;
use nexus_core::storage::native_history::{
    Change, Chunk, DraftCursor, Manifest, MessagePageProjection, NativeHistoryRepository,
    ReadDirection, ReadKeyPolicy, ReadQuery, ReadTable,
};
use serde_json::json;
use std::{env, fs};

fn main() {
    let args: Vec<_> = env::args().collect();
    let tables: Vec<String> = ["t11", "t4", "t7"].map(str::to_owned).into();
    let source = "D79E1805-F8D7-44CA-8643-444260A07D14";
    let epoch = "212510E9-B9EA-49C7-B1DA-72DE2D3D9498";
    let draft = DraftCursor {
        source_id: "AAEEBA80-8D66-407F-9B63-2A735AD71664".into(),
        last_sequence: 0,
        last_event_id: None,
        last_fingerprint: None,
    };
    let mut repo = NativeHistoryRepository::open(
        &args[1],
        DraftContext {
            account_id: "offline-fixture".into(),
            actor_id: "offline-actor".into(),
        },
        source.into(),
        epoch.into(),
        tables.clone(),
        None,
    )
    .unwrap();
    let rows: Vec<Change> = serde_json::from_slice(&fs::read(&args[2]).unwrap()).unwrap();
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
        changes: rows,
    };
    chunk.chunk_fingerprint = chunk.fingerprint();
    chunk.manifest.transaction_fingerprint = chunk
        .manifest
        .fingerprint(&[chunk.chunk_fingerprint.clone()]);
    let applied = repo
        .apply_chunk_json(chunk.to_value().to_string().as_bytes())
        .unwrap();
    let head = serde_json::from_value(applied["cursor"].clone()).unwrap();
    let read_tables = [ReadTable {
        table: "t7".into(),
        key_policy: ReadKeyPolicy::Blob,
    }];
    let read = repo.read_begin(&head, Some(&draft), &read_tables).unwrap()["readID"]
        .as_u64()
        .unwrap();
    let mut query = ReadQuery {
        lower: None,
        upper: None,
        direction: ReadDirection::Ascending,
        after_base64: None,
        limit: 128,
        include_values: true,
    };
    loop {
        let page = repo
            .read_query_projected(read, "t7", &query, MessagePageProjection::Layout)
            .unwrap();
        for row in page["records"].as_array().unwrap() {
            println!(
                "{}",
                json!({"key": row["keyBase64"], "layout": row["messageLayout"]})
            );
        }
        let Some(next) = page["nextBase64"].as_str() else {
            break;
        };
        query.after_base64 = Some(next.to_owned());
    }
    let _ = repo.read_end(read).unwrap();
}
