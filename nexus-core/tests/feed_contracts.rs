use nexus_core::feed::*;
use serde_json::{Value, json};
use std::collections::BTreeSet;

fn account() -> AccountId {
    AccountId::new("account-a").unwrap()
}
fn me() -> ActorId {
    ActorId::new("me").unwrap()
}
fn actor(id: &str) -> Author {
    Author::new(ActorId::new(id).unwrap(), format!("Author {id}"))
}
fn pid(id: &str) -> PostId {
    PostId::new(id).unwrap()
}
fn cid(id: &str) -> CommentId {
    CommentId::new(id).unwrap()
}
fn col(id: &str) -> CollectionId {
    CollectionId::new(id).unwrap()
}
fn state() -> FeedState {
    FeedState::new(account(), me())
}
fn post(id: &str, by: &str, at: i64) -> Post {
    Post::new(
        pid(id),
        actor(by),
        at,
        PostContent::text(format!("Text {id}")),
    )
}
fn with_post() -> FeedState {
    let mut s = state();
    s.ingest_post(post("p", "me", 10)).unwrap();
    s
}
fn draft(id: &str, text: &str) -> CommentDraft {
    CommentDraft::new(cid(id), CommentBody::text(text))
}
fn submit(s: &mut FeedState, id: &str, text: &str) -> CommentId {
    let revision = s
        .save_comment_draft(
            &pid("p"),
            s.draft_revision(&pid("p")),
            Some(draft(id, text)),
        )
        .unwrap();
    s.submit_comment(&pid("p"), revision, actor("me"), 100)
        .unwrap()
}
fn restore(value: Value) -> Result<FeedState, FeedError> {
    FeedState::from_snapshot_json(&account(), &me(), &serde_json::to_vec(&value).unwrap())
}
fn as_json(s: &FeedState) -> Value {
    serde_json::from_slice(&s.snapshot_json().unwrap()).unwrap()
}

#[test]
fn snapshots_preserve_scopes_revision_and_future_metadata() {
    let mut s = with_post();
    let precise: Value =
        serde_json::from_str("184467440737095516160012345678901234567890").unwrap();
    let mut value = as_json(&s);
    value["future_envelope"] = json!({"nested": [null, true, "текст"], "large": precise});
    value["posts"]["p"]["future_post"] = json!({"poll": {"not_implemented": true}});
    value["posts"]["p"]["content"]["future_format"] = json!([{"span": [0, 5]}]);
    value["preferences"]["future_pref"] = json!({"pinned": ["p"]});
    s = restore(value.clone()).unwrap();
    assert_eq!(as_json(&s), value);
    s.set_reaction(&pid("p"), Some(ReactionKind::Fire)).unwrap();
    let changed = as_json(&s);
    assert_eq!(changed["future_envelope"], value["future_envelope"]);
    assert_eq!(
        changed["posts"]["p"]["future_post"],
        value["posts"]["p"]["future_post"]
    );
    assert_eq!(
        changed["posts"]["p"]["content"]["future_format"],
        value["posts"]["p"]["content"]["future_format"]
    );
    assert_eq!(
        changed["preferences"]["future_pref"],
        value["preferences"]["future_pref"]
    );
    assert_eq!(changed["revision"], json!(2));
}

#[test]
fn restore_rejects_wrong_account_actor_and_future_schema() {
    let s = with_post();
    let bytes = s.snapshot_json().unwrap();
    assert!(matches!(
        FeedState::from_snapshot_json(&AccountId::new("other").unwrap(), &me(), &bytes),
        Err(FeedError::AccountMismatch)
    ));
    assert!(matches!(
        FeedState::from_snapshot_json(&account(), &ActorId::new("other").unwrap(), &bytes),
        Err(FeedError::ActorMismatch)
    ));
    let mut value = as_json(&s);
    value["version"] = json!(2);
    assert!(matches!(
        restore(value),
        Err(FeedError::UnsupportedVersion(2))
    ));
}

#[test]
fn malformed_duplicate_json_is_never_silently_merged() {
    let text = String::from_utf8(state().snapshot_json().unwrap()).unwrap();
    let duplicate = text.replacen("\"revision\":0", "\"revision\":0,\"revision\":9", 1);
    assert!(matches!(
        FeedState::from_snapshot_json(&account(), &me(), duplicate.as_bytes()),
        Err(FeedError::InvalidSnapshot(_))
    ));
    let duplicate_nested = text.replacen(
        "\"posts\":{}",
        "\"posts\":{},\"unknown\":{\"a\":1,\"a\":2}",
        1,
    );
    assert!(FeedState::from_snapshot_json(&account(), &me(), duplicate_nested.as_bytes()).is_err());
}

#[test]
fn invalid_identifiers_and_colliding_extensions_fail_before_commit() {
    assert!(PostId::new("").is_err());
    assert!(ActorId::new("\nuser").is_err());
    let mut s = state();
    let before = s.snapshot_json().unwrap();
    let mut value = post("p", "other", 0);
    value.extensions.insert("id".into(), json!("different"));
    assert!(s.ingest_post(value).is_err());
    assert_eq!(s.snapshot_json().unwrap(), before);
    let mut value = as_json(&s);
    value["account_id"] = json!("\u{0}");
    assert!(restore(value).is_err());
}

#[test]
fn imported_foreign_media_is_rejected_without_any_file_access() {
    let mut s = state();
    let mut value = post("p", "me", 0);
    let mut media = MediaRef::new(
        MediaId::new("m").unwrap(),
        AccountId::new("account-b").unwrap(),
        "video",
    );
    media.extensions.insert(
        "original_descriptor".into(),
        json!({"path": "/never/read/or/write"}),
    );
    value.content.media.push(media);
    assert_eq!(s.ingest_post(value), Err(FeedError::AccountMismatch));
    assert!(s.snapshot().posts.is_empty());
}

#[test]
fn stable_post_ids_replay_identically_and_refuse_replacement() {
    let mut s = with_post();
    let before = s.snapshot_json().unwrap();
    s.ingest_post(post("p", "me", 10)).unwrap();
    assert_eq!(s.snapshot_json().unwrap(), before);
    assert_eq!(
        s.ingest_post(post("p", "other", 10)),
        Err(FeedError::Conflict)
    );
    assert_eq!(
        s.publish_post(pid("forged"), actor("other"), PostContent::text("text"), 0),
        Err(FeedError::PermissionDenied)
    );
}

#[test]
fn reaction_switch_clear_and_same_selection_preserve_other_users_counts() {
    let mut s = state();
    let mut p = post("p", "other", 0);
    p.reactions.totals.insert("heart".into(), 8);
    p.reactions.totals.insert("future".into(), 3);
    s.ingest_post(p).unwrap();
    s.set_reaction(&pid("p"), Some(ReactionKind::Heart))
        .unwrap();
    let revision = s.snapshot().revision;
    s.set_reaction(&pid("p"), Some(ReactionKind::Heart))
        .unwrap();
    assert_eq!(s.snapshot().revision, revision);
    s.set_reaction(&pid("p"), Some(ReactionKind::Wow)).unwrap();
    let r = &s.post(&pid("p")).unwrap().reactions;
    assert_eq!(r.totals["heart"], 8);
    assert_eq!(r.totals["wow"], 1);
    assert_eq!(r.totals["future"], 3);
    s.toggle_reaction(&pid("p"), ReactionKind::Wow).unwrap();
    assert_eq!(s.post(&pid("p")).unwrap().reactions.selected, None);
    assert!(
        !s.post(&pid("p"))
            .unwrap()
            .reactions
            .totals
            .contains_key("wow")
    );
}

#[test]
fn counter_overflow_rolls_back_every_partial_change() {
    let mut s = state();
    let mut p = post("p", "me", 0);
    p.reactions.selected = Some(ReactionKind::Heart);
    p.reactions.totals.insert("heart".into(), 1);
    p.reactions.totals.insert("fire".into(), u64::MAX);
    s.ingest_post(p).unwrap();
    let before = s.snapshot_json().unwrap();
    assert_eq!(
        s.set_reaction(&pid("p"), Some(ReactionKind::Fire)),
        Err(FeedError::CounterExhausted)
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
    let mut value = as_json(&s);
    value["revision"] = json!(u64::MAX);
    let mut s = restore(value).unwrap();
    let before = s.snapshot_json().unwrap();
    assert_eq!(
        s.set_bookmark(&pid("p"), true),
        Err(FeedError::CounterExhausted)
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
}

#[test]
fn collections_keep_bookmark_invariants_without_deleting_posts() {
    let mut s = with_post();
    s.create_collection(col("c"), "Useful".into()).unwrap();
    s.set_collection_post(&col("c"), pid("p"), true).unwrap();
    assert!(s.snapshot().preferences.bookmarks.contains(&pid("p")));
    s.rename_collection(&col("c"), "Renamed".into()).unwrap();
    let query = FeedQuery {
        collection: Some(col("c")),
        ..FeedQuery::default()
    };
    assert_eq!(s.page(&query, None, 10).unwrap().posts.len(), 1);
    s.set_bookmark(&pid("p"), false).unwrap();
    assert!(s.snapshot().collections[&col("c")].posts.is_empty());
    s.delete_collection(&col("c")).unwrap();
    assert!(s.post(&pid("p")).is_some());
}

#[test]
fn deterministic_paging_ties_filters_and_cursor_scope() {
    let mut s = state();
    for id in ["a", "c", "b"] {
        let mut p = post(id, "alice", 10);
        p.content.tags.push("Rust".into());
        s.ingest_post(p).unwrap();
    }
    let query = FeedQuery {
        tag: Some("rUsT".into()),
        search: "ALICE".into(),
        ..FeedQuery::default()
    };
    let first = s.page(&query, None, 2).unwrap();
    assert_eq!(
        first
            .posts
            .iter()
            .map(|p| p.id.as_str())
            .collect::<Vec<_>>(),
        vec!["c", "b"]
    );
    assert_eq!(
        s.page(&query, first.next.as_ref(), 2).unwrap().posts[0].id,
        pid("a")
    );
    assert_eq!(
        s.page(&FeedQuery::default(), first.next.as_ref(), 2),
        Err(FeedError::StaleCursor)
    );
    let other = FeedState::new(AccountId::new("b").unwrap(), me());
    assert_eq!(
        other.page(&query, first.next.as_ref(), 2),
        Err(FeedError::StaleCursor)
    );
    s.set_bookmark(&pid("a"), true).unwrap();
    assert_eq!(
        s.page(&query, first.next.as_ref(), 2),
        Err(FeedError::StaleCursor)
    );
}

#[test]
fn following_interest_rank_and_visibility_preserve_mode_positions() {
    let mut s = state();
    let mut a = post("a", "alice", 10);
    a.content.category = Some("design".into());
    let mut b = post("b", "bob", 20);
    b.content.community_id = Some("community".into());
    s.ingest_post(a).unwrap();
    s.ingest_post(b).unwrap();
    s.set_interests(BTreeSet::from(["design".into()])).unwrap();
    assert_eq!(
        s.page(&FeedQuery::default(), None, 10).unwrap().posts[0].id,
        pid("a")
    );
    let following = FeedQuery {
        mode: FeedMode::Following,
        ..FeedQuery::default()
    };
    assert!(s.page(&following, None, 10).unwrap().posts.is_empty());
    s.follow_community("community".into(), true).unwrap();
    s.set_read_position(FeedMode::Following, Some(pid("b")))
        .unwrap();
    s.set_read_position(FeedMode::ForYou, Some(pid("a")))
        .unwrap();
    s.follow_community("community".into(), false).unwrap();
    assert_eq!(s.read_position(FeedMode::Following), None);
    assert_eq!(s.read_position(FeedMode::ForYou), Some(&pid("a")));
    s.set_hidden(pid("a"), true).unwrap();
    assert_eq!(s.read_position(FeedMode::ForYou), None);
    s.block_author(ActorId::new("bob").unwrap(), true).unwrap();
    assert!(
        s.page(&FeedQuery::default(), None, 10)
            .unwrap()
            .posts
            .is_empty()
    );
}

#[test]
fn stale_draft_cannot_replace_newer_input_or_resurrect_submitted_text() {
    let mut s = with_post();
    let first = s
        .save_comment_draft(&pid("p"), 0, Some(draft("c", "first")))
        .unwrap();
    let second = s
        .save_comment_draft(&pid("p"), first, Some(draft("c", "latest")))
        .unwrap();
    assert_eq!(
        s.save_comment_draft(&pid("p"), first, Some(draft("c", "stale"))),
        Err(FeedError::StaleDraft)
    );
    s.submit_comment(&pid("p"), second, actor("me"), 30)
        .unwrap();
    let bytes = s.snapshot_json().unwrap();
    let mut s = FeedState::from_snapshot_json(&account(), &me(), &bytes).unwrap();
    assert_eq!(
        s.save_comment_draft(&pid("p"), second, Some(draft("c", "latest"))),
        Err(FeedError::StaleDraft)
    );
    assert_eq!(
        s.submit_comment(&pid("p"), second, actor("me"), 30),
        Err(FeedError::StaleDraft)
    );
    assert!(s.draft_slot(&pid("p")).unwrap().draft.is_none());
    assert_eq!(s.post(&pid("p")).unwrap().comments.len(), 1);
    assert_eq!(s.post(&pid("p")).unwrap().comments[0].body.text, "latest");
}

#[test]
fn explicit_clear_invalidates_even_initial_pending_autosave() {
    let mut s = with_post();
    let revision = s.save_comment_draft(&pid("p"), 0, None).unwrap();
    assert_eq!(revision, 1);
    assert_eq!(
        s.save_comment_draft(&pid("p"), 0, Some(draft("c", "late"))),
        Err(FeedError::StaleDraft)
    );
}

#[test]
fn drafts_are_isolated_by_post_and_media_account() {
    let mut s = with_post();
    s.ingest_post(post("q", "other", 0)).unwrap();
    s.save_comment_draft(&pid("p"), 0, Some(draft("c", "p draft")))
        .unwrap();
    s.save_comment_draft(&pid("q"), 0, Some(draft("d", "q draft")))
        .unwrap();
    let mut wrong = draft("e", "foreign file");
    wrong.body.media.push(MediaRef::new(
        MediaId::new("m").unwrap(),
        AccountId::new("b").unwrap(),
        "photo",
    ));
    let before = s.snapshot_json().unwrap();
    assert_eq!(
        s.save_comment_draft(&pid("q"), 1, Some(wrong)),
        Err(FeedError::AccountMismatch)
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
    s.submit_comment(&pid("p"), 1, actor("me"), 15).unwrap();
    assert_eq!(
        s.draft_slot(&pid("q"))
            .unwrap()
            .draft
            .as_ref()
            .unwrap()
            .body
            .text,
        "q draft"
    );
}

#[test]
fn reply_quote_survives_source_edit_delete_and_keeps_source_order() {
    let mut s = with_post();
    submit(&mut s, "c", "original");
    let mut response = draft("r", "reply");
    response.reply_to = Some(cid("c"));
    let revision = s
        .save_comment_draft(&pid("p"), s.draft_revision(&pid("p")), Some(response))
        .unwrap();
    s.submit_comment(&pid("p"), revision, actor("me"), 200)
        .unwrap();
    s.edit_comment(&pid("p"), &cid("c"), 1, "edited".into(), 210)
        .unwrap();
    s.delete_comment(&pid("p"), &cid("c"), 2, 220).unwrap();
    let comments = &s.post(&pid("p")).unwrap().comments;
    assert_eq!(
        comments.iter().map(|c| c.id.as_str()).collect::<Vec<_>>(),
        vec!["c", "r"]
    );
    assert_eq!(comments[0].deleted_at_ms, Some(220));
    assert!(comments[0].body.text.is_empty());
    assert_eq!(comments[1].reply.as_ref().unwrap().text, "original");
    assert_eq!(comments[1].reply.as_ref().unwrap().comment_id, cid("c"));
}

#[test]
fn reply_target_must_belong_to_same_post_and_remain_live_at_send() {
    let mut s = with_post();
    submit(&mut s, "source", "original");
    s.ingest_post(post("q", "other", 0)).unwrap();
    let mut d = draft("reply", "hi");
    d.reply_to = Some(cid("source"));
    assert_eq!(
        s.save_comment_draft(&pid("q"), 0, Some(d.clone())),
        Err(FeedError::NotFound)
    );
    let revision = s
        .save_comment_draft(&pid("p"), s.draft_revision(&pid("p")), Some(d))
        .unwrap();
    s.delete_comment(&pid("p"), &cid("source"), 1, 150).unwrap();
    assert_eq!(
        s.submit_comment(&pid("p"), revision, actor("me"), 200),
        Err(FeedError::DeletedSource)
    );
    assert!(s.draft_slot(&pid("p")).unwrap().draft.is_some());
}

#[test]
fn own_edit_delete_permission_and_content_revision_are_enforced() {
    let mut s = with_post();
    let mut p = post("other", "alice", 0);
    p.comments.push(Comment::new(
        cid("foreign"),
        actor("alice"),
        2,
        CommentBody::text("keep"),
    ));
    s.ingest_post(p).unwrap();
    let before = s.snapshot_json().unwrap();
    assert_eq!(
        s.edit_post(&pid("other"), 1, PostContent::text("oops"), 20),
        Err(FeedError::PermissionDenied)
    );
    assert_eq!(
        s.delete_comment(&pid("other"), &cid("foreign"), 1, 10),
        Err(FeedError::PermissionDenied)
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
    submit(&mut s, "own", "old");
    s.edit_comment(&pid("p"), &cid("own"), 1, "new".into(), 101)
        .unwrap();
    assert_eq!(
        s.edit_comment(&pid("p"), &cid("own"), 1, "stale".into(), 102),
        Err(FeedError::Conflict)
    );
    assert_eq!(
        s.post(&pid("p")).unwrap().comments[0].edited_at_ms,
        Some(101)
    );
}

#[test]
fn duplicate_comment_ids_across_posts_or_drafts_are_rejected() {
    let mut s = with_post();
    submit(&mut s, "c", "existing");
    let mut q = post("q", "other", 0);
    q.comments.push(Comment::new(
        cid("c"),
        actor("other"),
        1,
        CommentBody::text("duplicate"),
    ));
    assert_eq!(s.ingest_post(q), Err(FeedError::Conflict));
    assert_eq!(
        s.save_comment_draft(
            &pid("p"),
            s.draft_revision(&pid("p")),
            Some(draft("c", "resurrect"))
        ),
        Err(FeedError::Conflict)
    );
}

#[test]
fn forwarding_excludes_pending_draft_and_survives_noncontent_reactions() {
    let mut s = with_post();
    submit(&mut s, "c", "published");
    s.save_comment_draft(
        &pid("p"),
        s.draft_revision(&pid("p")),
        Some(draft("pending", "PRIVATE DRAFT")),
    )
    .unwrap();
    let forward = s.forward_comment(&pid("p"), &cid("c")).unwrap();
    assert!(
        !serde_json::to_string(&forward)
            .unwrap()
            .contains("PRIVATE DRAFT")
    );
    s.set_reaction(&pid("p"), Some(ReactionKind::Laugh))
        .unwrap();
    s.set_comment_reaction(&pid("p"), &cid("c"), Some(ReactionKind::Heart))
        .unwrap();
    s.validate_forward(&forward).unwrap();
    assert_eq!(
        s.draft_slot(&pid("p"))
            .unwrap()
            .draft
            .as_ref()
            .unwrap()
            .body
            .text,
        "PRIVATE DRAFT"
    );
}

#[test]
fn forward_is_invalid_after_content_edit_deletion_or_payload_tampering() {
    let mut s = with_post();
    submit(&mut s, "c", "published");
    let forward = s.forward_comment(&pid("p"), &cid("c")).unwrap();
    let mut forged = forward.clone();
    forged.text = "forged".into();
    assert_eq!(s.validate_forward(&forged), Err(FeedError::Conflict));
    s.edit_comment(&pid("p"), &cid("c"), 1, "changed".into(), 101)
        .unwrap();
    assert_eq!(s.validate_forward(&forward), Err(FeedError::Conflict));
    let forward = s.forward_comment(&pid("p"), &cid("c")).unwrap();
    s.delete_comment(&pid("p"), &cid("c"), 2, 102).unwrap();
    assert_eq!(s.validate_forward(&forward), Err(FeedError::DeletedSource));
    let post_forward = s.forward_post(&pid("p")).unwrap();
    s.delete_post(&pid("p"), 1, 120).unwrap();
    assert_eq!(
        s.validate_forward(&post_forward),
        Err(FeedError::DeletedSource)
    );
}

#[test]
fn forward_checks_parent_context_account_and_preserves_opaque_media() {
    let mut s = state();
    let mut p = post("p", "me", 10);
    let mut m = MediaRef::new(MediaId::new("m").unwrap(), account(), "photo");
    m.extensions.insert(
        "descriptor".into(),
        json!({"legacy_path":"/untouched/original","width":100}),
    );
    p.content.media.push(m.clone());
    s.ingest_post(p).unwrap();
    let forward = s.forward_post(&pid("p")).unwrap();
    assert_eq!(forward.media, vec![m]);
    let other = FeedState::new(AccountId::new("b").unwrap(), me());
    assert_eq!(
        other.validate_forward(&forward),
        Err(FeedError::AccountMismatch)
    );
    let mut content = s.post(&pid("p")).unwrap().content.clone();
    content.title = "new context".into();
    s.edit_post(&pid("p"), 1, content, 20).unwrap();
    assert_eq!(s.validate_forward(&forward), Err(FeedError::Conflict));
}

#[test]
fn deleted_parent_clears_active_draft_collection_and_read_positions() {
    let mut s = with_post();
    submit(&mut s, "c", "saved");
    s.save_comment_draft(
        &pid("p"),
        s.draft_revision(&pid("p")),
        Some(draft("pending", "draft")),
    )
    .unwrap();
    s.create_collection(col("c"), "C".into()).unwrap();
    s.set_collection_post(&col("c"), pid("p"), true).unwrap();
    s.set_read_position(FeedMode::ForYou, Some(pid("p")))
        .unwrap();
    s.set_comment_position(&pid("p"), Some(cid("c"))).unwrap();
    s.delete_post(&pid("p"), 1, 200).unwrap();
    assert_eq!(s.read_position(FeedMode::ForYou), None);
    assert!(s.snapshot().preferences.comment_reading.is_empty());
    assert!(s.draft_slot(&pid("p")).unwrap().draft.is_none());
    assert!(s.snapshot().collections[&col("c")].posts.is_empty());
    assert!(
        s.page(&FeedQuery::default(), None, 20)
            .unwrap()
            .posts
            .is_empty()
    );
    assert!(s.post(&pid("p")).unwrap().deleted_at_ms.is_some());
}

#[test]
fn active_comment_draft_limit_does_not_discard_saved_content() {
    let mut s = state();
    for i in 0..21 {
        s.ingest_post(post(&format!("p{i}"), "other", 0)).unwrap();
    }
    for i in 0..20 {
        s.save_comment_draft(
            &pid(&format!("p{i}")),
            0,
            Some(draft(&format!("d{i}"), "saved")),
        )
        .unwrap();
    }
    let before = s.snapshot_json().unwrap();
    assert!(
        s.save_comment_draft(&pid("p20"), 0, Some(draft("d20", "new")))
            .is_err()
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
    s.save_comment_draft(&pid("p0"), 1, None).unwrap();
    s.save_comment_draft(&pid("p20"), 0, Some(draft("d20", "new")))
        .unwrap();
}

#[test]
fn invalid_snapshot_references_fail_instead_of_truncating_uncovered_data() {
    let s = with_post();
    let mut value = as_json(&s);
    value["posts"]["wrong-key"] = value["posts"]["p"].clone();
    assert!(matches!(restore(value), Err(FeedError::Conflict)));
    let mut value = as_json(&s);
    value["preferences"]["bookmarks"] = json!(["absent"]);
    assert!(matches!(restore(value), Err(FeedError::NotFound)));
    let mut value = as_json(&s);
    value["posts"]["p"]["reactions"]["selected"] = json!("heart");
    assert!(restore(value).is_err());
}
