use nexus_core::feed::*;
use serde_json::{Value, json};

fn account() -> AccountId {
    AccountId::new("a").unwrap()
}
fn me() -> ActorId {
    ActorId::new("me").unwrap()
}
fn author(id: &str) -> Author {
    Author::new(ActorId::new(id).unwrap(), id)
}
fn pid(id: &str) -> PostId {
    PostId::new(id).unwrap()
}
fn option(id: &str) -> PollOptionId {
    PollOptionId::new(id).unwrap()
}
fn state() -> FeedState {
    FeedState::new(account(), me())
}
fn poll() -> Poll {
    Poll::new(
        PollId::new("poll").unwrap(),
        "Tea or coffee?",
        vec![
            PollOption::new(option("tea"), "Tea"),
            PollOption::new(option("coffee"), "Coffee"),
        ],
    )
}
fn poll_content() -> PostContent {
    let mut c = PostContent::text("");
    c.kind = "poll".into();
    c.poll = Some(poll());
    c
}
fn with_poll(by: &str) -> FeedState {
    let mut s = state();
    s.ingest_post(Post::new(pid("p"), author(by), 10, poll_content()))
        .unwrap();
    s
}
fn saved_poll(s: &FeedState) -> &Poll {
    s.post(&pid("p")).unwrap().content.poll.as_ref().unwrap()
}
fn restart(s: &FeedState) -> FeedState {
    FeedState::from_snapshot_json(&account(), &me(), &s.snapshot_json().unwrap()).unwrap()
}

#[test]
fn old_v1_snapshot_without_new_optional_fields_restores() {
    let mut s = state();
    s.publish_post(pid("p"), author("me"), PostContent::text("old"), 0)
        .unwrap();
    let mut value: Value = serde_json::from_slice(&s.snapshot_json().unwrap()).unwrap();
    value.as_object_mut().unwrap().remove("post_draft");
    value["posts"]["p"]["content"]
        .as_object_mut()
        .unwrap()
        .remove("poll");
    value["future"] = json!({"keep":true});
    let restored =
        FeedState::from_snapshot_json(&account(), &me(), &serde_json::to_vec(&value).unwrap())
            .unwrap();
    assert_eq!(restored.post_draft_revision(), 0);
    assert!(restored.post_draft_slot().draft.is_none());
    assert!(restored.post(&pid("p")).unwrap().content.poll.is_none());
    assert_eq!(
        restored.snapshot().extensions["future"],
        json!({"keep":true})
    );
}

#[test]
fn publication_accepts_only_current_draft_version_and_clears_atomically() {
    let mut s = state();
    let first = s
        .save_post_draft(
            0,
            Some(PostDraft::new(pid("post"), PostContent::text("first"))),
        )
        .unwrap();
    let second = s
        .save_post_draft(
            first,
            Some(PostDraft::new(pid("post"), PostContent::text("latest"))),
        )
        .unwrap();
    let before = s.snapshot_json().unwrap();
    assert_eq!(
        s.publish_draft(first, author("me"), 10),
        Err(FeedError::StaleDraft)
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
    assert_eq!(
        s.publish_draft(second, author("other"), 10),
        Err(FeedError::PermissionDenied)
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
    assert_eq!(
        s.publish_draft(second, author("me"), 10).unwrap(),
        pid("post")
    );
    assert_eq!(s.post(&pid("post")).unwrap().content.text, "latest");
    assert!(s.post_draft_slot().draft.is_none());
    let mut s = restart(&s);
    assert_eq!(
        s.save_post_draft(
            second,
            Some(PostDraft::new(pid("post"), PostContent::text("late")))
        ),
        Err(FeedError::StaleDraft)
    );
    assert_eq!(
        s.publish_draft(second, author("me"), 10),
        Err(FeedError::StaleDraft)
    );
    assert_eq!(s.snapshot().posts.len(), 1);
}

#[test]
fn publication_draft_preserves_media_and_unknown_fields_on_fresh_autosave() {
    let mut s = state();
    let mut content = PostContent::text("first");
    content
        .extensions
        .insert("future_format".into(), json!({"v":3}));
    let mut media = MediaRef::new(MediaId::new("m").unwrap(), account(), "photo");
    media
        .extensions
        .insert("opaque_descriptor".into(), json!({"source":"untouched"}));
    content.media.push(media);
    let mut d = PostDraft::new(pid("p"), content);
    d.extensions.insert("future_draft".into(), json!([1, 2, 3]));
    let first = s.save_post_draft(0, Some(d)).unwrap();
    let mut next = PostContent::text("updated");
    next.media.push(MediaRef::new(
        MediaId::new("m").unwrap(),
        account(),
        "photo",
    ));
    let second = s
        .save_post_draft(first, Some(PostDraft::new(pid("p"), next)))
        .unwrap();
    let s = restart(&s);
    let d = s.post_draft_slot().draft.as_ref().unwrap();
    assert_eq!(d.extensions["future_draft"], json!([1, 2, 3]));
    assert_eq!(d.content.extensions["future_format"], json!({"v":3}));
    assert_eq!(
        d.content.media[0].extensions["opaque_descriptor"],
        json!({"source":"untouched"})
    );
    let mut s = s;
    s.publish_draft(second, author("me"), 10).unwrap();
    assert_eq!(
        s.post(&pid("p")).unwrap().extensions["draft_metadata"]["future_draft"],
        json!([1, 2, 3])
    );
}

#[test]
fn clear_draft_invalidates_pending_writes_and_does_not_mix_new_identity() {
    let mut s = state();
    s.save_post_draft(0, None).unwrap();
    assert_eq!(
        s.save_post_draft(0, Some(PostDraft::new(pid("p"), PostContent::text("late")))),
        Err(FeedError::StaleDraft)
    );
    let mut old = PostDraft::new(pid("p"), PostContent::text("old"));
    old.extensions.insert("old_only".into(), json!(true));
    let r = s.save_post_draft(1, Some(old)).unwrap();
    s.save_post_draft(
        r,
        Some(PostDraft::new(pid("different"), PostContent::text("new"))),
    )
    .unwrap();
    assert!(
        !s.post_draft_slot()
            .draft
            .as_ref()
            .unwrap()
            .extensions
            .contains_key("old_only")
    );
}

#[test]
fn invalid_publish_leaves_incomplete_poll_draft_available_for_repair() {
    let mut s = state();
    let mut content = poll_content();
    content.poll.as_mut().unwrap().question.clear();
    content.poll.as_mut().unwrap().options[1].text.clear();
    let first = s
        .save_post_draft(0, Some(PostDraft::new(pid("p"), content)))
        .unwrap();
    let before = s.snapshot_json().unwrap();
    assert!(s.publish_draft(first, author("me"), 10).is_err());
    assert_eq!(s.snapshot_json().unwrap(), before);
    let second = s
        .save_post_draft(first, Some(PostDraft::new(pid("p"), poll_content())))
        .unwrap();
    s.publish_draft(second, author("me"), 10).unwrap();
    assert_eq!(saved_poll(&s).options.len(), 2);
}

#[test]
fn owned_post_edit_and_comment_autosave_retain_opaque_metadata() {
    let mut s = state();
    let mut content = PostContent::text("old");
    content
        .extensions
        .insert("future_layout".into(), json!({"preserve":true}));
    s.publish_post(pid("p"), author("me"), content, 0).unwrap();
    s.edit_post(&pid("p"), 1, PostContent::text("new"), 10)
        .unwrap();
    assert_eq!(
        s.post(&pid("p")).unwrap().content.extensions["future_layout"],
        json!({"preserve":true})
    );
    let id = CommentId::new("c").unwrap();
    let mut draft = CommentDraft::new(id.clone(), CommentBody::text("first"));
    draft.extensions.insert("future_draft".into(), json!(7));
    draft.body.extensions.insert("future_body".into(), json!(8));
    let first = s.save_comment_draft(&pid("p"), 0, Some(draft)).unwrap();
    s.save_comment_draft(
        &pid("p"),
        first,
        Some(CommentDraft::new(id, CommentBody::text("new"))),
    )
    .unwrap();
    let draft = s.draft_slot(&pid("p")).unwrap().draft.as_ref().unwrap();
    assert_eq!(draft.extensions["future_draft"], json!(7));
    assert_eq!(draft.body.extensions["future_body"], json!(8));
}

#[test]
fn poll_vote_switch_clear_and_duplicate_are_counted_once() {
    let mut s = with_poll("other");
    s.set_poll_vote(&pid("p"), Some(option("tea"))).unwrap();
    let r = s.snapshot().revision;
    s.set_poll_vote(&pid("p"), Some(option("tea"))).unwrap();
    assert_eq!(s.snapshot().revision, r);
    assert_eq!(saved_poll(&s).total_votes().unwrap(), 1);
    s.set_poll_vote(&pid("p"), Some(option("coffee"))).unwrap();
    assert_eq!(saved_poll(&s).options[0].votes, 0);
    assert_eq!(saved_poll(&s).options[1].votes, 1);
    let mut s = restart(&s);
    assert_eq!(saved_poll(&s).selected, Some(option("coffee")));
    s.set_poll_vote(&pid("p"), None).unwrap();
    assert_eq!(saved_poll(&s).total_votes().unwrap(), 0);
    let before = s.snapshot_json().unwrap();
    assert_eq!(
        s.set_poll_vote(&pid("p"), Some(option("missing"))),
        Err(FeedError::NotFound)
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
}

#[test]
fn vote_aggregate_overflow_is_atomic_and_keeps_existing_selection() {
    let mut s = state();
    let mut content = poll_content();
    content.poll.as_mut().unwrap().options[0].votes = u64::MAX;
    s.ingest_post(Post::new(pid("p"), author("other"), 0, content))
        .unwrap();
    let before = s.snapshot_json().unwrap();
    assert_eq!(
        s.set_poll_vote(&pid("p"), Some(option("coffee"))),
        Err(FeedError::CounterExhausted)
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
    assert_eq!(saved_poll(&s).selected, None);
}

#[test]
fn poll_close_is_author_only_and_blocks_vote_and_clear() {
    let mut other = with_poll("other");
    assert_eq!(
        other.close_poll(&pid("p"), 1, 20),
        Err(FeedError::PermissionDenied)
    );
    let mut s = with_poll("me");
    s.set_poll_vote(&pid("p"), Some(option("tea"))).unwrap();
    s.close_poll(&pid("p"), 1, 20).unwrap();
    assert_eq!(saved_poll(&s).closed_at_ms, Some(20));
    assert_eq!(
        s.set_poll_vote(&pid("p"), Some(option("coffee"))),
        Err(FeedError::PollClosed)
    );
    assert_eq!(s.set_poll_vote(&pid("p"), None), Err(FeedError::PollClosed));
    let mut s = restart(&s);
    s.close_poll(&pid("p"), 2, 30).unwrap();
    assert_eq!(saved_poll(&s).closed_at_ms, Some(20));
}

#[test]
fn poll_definition_is_not_mutated_via_generic_post_edit() {
    let mut s = with_poll("me");
    let mut changed = s.post(&pid("p")).unwrap().content.clone();
    changed.poll.as_mut().unwrap().options[0].text = "changed option".into();
    assert_eq!(
        s.edit_post(&pid("p"), 1, changed, 20),
        Err(FeedError::Conflict)
    );
    s.edit_post(&pid("p"), 1, PostContent::text("new caption"), 20)
        .unwrap();
    assert_eq!(saved_poll(&s).options[0].text, "Tea");
    assert_eq!(s.post(&pid("p")).unwrap().content.text, "new caption");
}

#[test]
fn forwarded_poll_definition_has_no_fake_live_counts_and_rechecks_close() {
    let mut s = with_poll("me");
    let forwarded = s.forward_post(&pid("p")).unwrap();
    assert_eq!(forwarded.poll.as_ref().unwrap().question, "Tea or coffee?");
    assert!(
        !serde_json::to_string(&forwarded.poll)
            .unwrap()
            .contains("votes")
    );
    s.set_poll_vote(&pid("p"), Some(option("tea"))).unwrap();
    s.validate_forward(&forwarded).unwrap();
    s.close_poll(&pid("p"), 1, 20).unwrap();
    assert_eq!(s.validate_forward(&forwarded), Err(FeedError::Conflict));
}

#[test]
fn polls_reject_duplicate_options_and_fabricated_new_votes() {
    let mut s = state();
    let mut invalid = poll_content();
    invalid.poll.as_mut().unwrap().options[1].text = " TEA ".into();
    assert!(
        s.publish_post(pid("bad"), author("me"), invalid, 0)
            .is_err()
    );
    let mut invalid = poll_content();
    invalid.poll.as_mut().unwrap().options[1].id = option("tea");
    assert!(
        s.publish_post(pid("bad"), author("me"), invalid, 0)
            .is_err()
    );
    let mut invalid = poll_content();
    invalid.poll.as_mut().unwrap().options[0].votes = 4;
    assert!(
        s.publish_post(pid("bad"), author("me"), invalid, 0)
            .is_err()
    );
    assert!(s.snapshot().posts.is_empty());
}

#[test]
fn post_draft_foreign_media_failure_preserves_current_input() {
    let mut s = state();
    s.save_post_draft(0, Some(PostDraft::new(pid("p"), PostContent::text("keep"))))
        .unwrap();
    let mut content = PostContent::text("new");
    content.media.push(MediaRef::new(
        MediaId::new("m").unwrap(),
        AccountId::new("b").unwrap(),
        "photo",
    ));
    let before = s.snapshot_json().unwrap();
    assert_eq!(
        s.save_post_draft(1, Some(PostDraft::new(pid("p"), content))),
        Err(FeedError::AccountMismatch)
    );
    assert_eq!(s.snapshot_json().unwrap(), before);
}

#[test]
fn caption_edit_retains_votes_cast_after_editor_open_and_opaque_noop_revision() {
    let mut s = with_poll("me");
    let mut editor_content = s.post(&pid("p")).unwrap().content.clone();
    let content_revision = s.post(&pid("p")).unwrap().revision;
    s.set_poll_vote(&pid("p"), Some(option("tea"))).unwrap();
    editor_content.text = "new caption".into();
    s.edit_post(&pid("p"), content_revision, editor_content, 20)
        .unwrap();
    assert_eq!(saved_poll(&s).selected, Some(option("tea")));
    assert_eq!(saved_poll(&s).total_votes().unwrap(), 1);

    let mut content = PostContent::text("same");
    content
        .extensions
        .insert("future".into(), json!({"preserve":true}));
    s.publish_post(pid("other"), author("me"), content, 0)
        .unwrap();
    let before = s.snapshot_json().unwrap();
    s.edit_post(&pid("other"), 1, PostContent::text("same"), 10)
        .unwrap();
    assert_eq!(s.snapshot_json().unwrap(), before);
}
