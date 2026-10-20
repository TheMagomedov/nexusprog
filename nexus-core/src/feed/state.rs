use super::model::*;
use serde::de::{MapAccess, SeqAccess, Visitor};
use serde::{Deserialize, Deserializer};
use std::collections::{BTreeMap, BTreeSet};
use std::fmt;

const MAX_SNAPSHOT_BYTES: usize = 64 * 1024 * 1024;

/// A single account/actor view. State becomes visible only after a successful
/// validated mutation. Persistence adapters must commit a clone with CAS before
/// replacing their live state; this type itself does no I/O.
#[derive(Clone, Debug)]
pub struct FeedState {
    snapshot: FeedSnapshot,
}

impl FeedState {
    pub fn new(account: AccountId, actor: ActorId) -> Self {
        Self {
            snapshot: FeedSnapshot {
                version: SNAPSHOT_VERSION,
                revision: 0,
                account_id: account,
                actor_id: actor,
                posts: BTreeMap::new(),
                preferences: Preferences::default(),
                collections: BTreeMap::new(),
                comment_drafts: BTreeMap::new(),
                post_draft: PostDraftSlot::default(),
                extensions: Extensions::new(),
            },
        }
    }
    pub fn snapshot(&self) -> &FeedSnapshot {
        &self.snapshot
    }
    pub fn account_id(&self) -> &AccountId {
        &self.snapshot.account_id
    }
    pub fn actor_id(&self) -> &ActorId {
        &self.snapshot.actor_id
    }

    pub fn from_snapshot_json(
        account: &AccountId,
        actor: &ActorId,
        bytes: &[u8],
    ) -> Result<Self, FeedError> {
        if bytes.len() > MAX_SNAPSHOT_BYTES {
            return Err(FeedError::InvalidInput("snapshot exceeds 64 MiB"));
        }
        // First pass refuses duplicate JSON keys at every depth. A plain map
        // decoder would otherwise silently discard conflicting IDs/metadata.
        serde_json::from_slice::<UniqueJson>(bytes).map_err(json_error)?;
        let snapshot: FeedSnapshot = serde_json::from_slice(bytes).map_err(json_error)?;
        if &snapshot.account_id != account {
            return Err(FeedError::AccountMismatch);
        }
        if &snapshot.actor_id != actor {
            return Err(FeedError::ActorMismatch);
        }
        validate(&snapshot)?;
        Ok(Self { snapshot })
    }
    pub fn snapshot_json(&self) -> Result<Vec<u8>, FeedError> {
        validate(&self.snapshot)?;
        let bytes = serde_json::to_vec(&self.snapshot).map_err(json_error)?;
        if bytes.len() > MAX_SNAPSHOT_BYTES {
            return Err(FeedError::InvalidInput("snapshot exceeds 64 MiB"));
        }
        Ok(bytes)
    }

    /// Trusted import/event adapter only, not a user edit API. It accepts an
    /// identical replay, refuses replacement and validates all account refs.
    /// Real migration must explicitly map legacy IDs into this independent model.
    pub fn ingest_post(&mut self, post: Post) -> Result<(), FeedError> {
        self.mutate(|s| {
            if let Some(existing) = s.posts.get(&post.id) {
                return if existing == &post {
                    Ok(())
                } else {
                    Err(FeedError::Conflict)
                };
            }
            s.posts.insert(post.id.clone(), post);
            Ok(())
        })
    }
    pub fn publish_post(
        &mut self,
        id: PostId,
        author: Author,
        content: PostContent,
        at_ms: i64,
    ) -> Result<(), FeedError> {
        if author.id != self.snapshot.actor_id {
            return Err(FeedError::PermissionDenied);
        }
        if !content.has_content() {
            return Err(FeedError::InvalidInput("empty post"));
        }
        validate_draft_content(&content, &self.snapshot.account_id)?;
        self.ingest_post(Post::new(id, author, at_ms, content))
    }
    pub fn post(&self, id: &PostId) -> Option<&Post> {
        self.snapshot.posts.get(id)
    }

    pub fn edit_post(
        &mut self,
        id: &PostId,
        expected_revision: u64,
        content: PostContent,
        at_ms: i64,
    ) -> Result<(), FeedError> {
        if !content.has_content() {
            return Err(FeedError::InvalidInput("empty post"));
        }
        self.mutate(|s| {
            let actor = s.actor_id.clone();
            let post = available_mut(s, id)?;
            require_owner(&post.author.id, &actor)?;
            if post.revision != expected_revision {
                return Err(FeedError::Conflict);
            }
            let mut content = content;
            merge_content_metadata(&post.content, &mut content);
            if let Some(poll) = &post.content.poll {
                // A caption editor may hold an older vote counter/selection.
                // It can only retain the definition, never replace live votes.
                if content
                    .poll
                    .as_ref()
                    .is_some_and(|incoming| incoming.definition() != poll.definition())
                {
                    return Err(FeedError::Conflict);
                }
                content.poll = Some(poll.clone());
            } else if content.poll.is_some() {
                return Err(FeedError::Conflict);
            }
            if post.content != content {
                require_time(at_ms, post.created_at_ms)?;
                post.revision = increment(post.revision)?;
                post.content = content;
                post.edited_at_ms = Some(at_ms);
            }
            Ok(())
        })
    }
    pub fn delete_post(
        &mut self,
        id: &PostId,
        expected_revision: u64,
        at_ms: i64,
    ) -> Result<(), FeedError> {
        self.mutate(|s| {
            let post = s.posts.get_mut(id).ok_or(FeedError::NotFound)?;
            require_owner(&post.author.id, &s.actor_id)?;
            if post.revision != expected_revision {
                return Err(FeedError::Conflict);
            }
            if post.deleted_at_ms.is_none() {
                require_time(at_ms, post.created_at_ms)?;
                post.revision = increment(post.revision)?;
                post.deleted_at_ms = Some(at_ms);
                // Keep the tombstone and opaque imported metadata. Secure erase
                // and media garbage collection require a complete reference audit.
                post.content.title.clear();
                post.content.text.clear();
                post.content.media.clear();
                post.reactions.totals.clear();
                post.reactions.selected = None;
                s.preferences.bookmarks.remove(id);
                for collection in s.collections.values_mut() {
                    collection.posts.remove(id);
                }
                if let Some(slot) = s.comment_drafts.get_mut(id) {
                    if slot.draft.is_some() {
                        slot.revision = increment(slot.revision)?;
                        slot.draft = None;
                    }
                }
            }
            Ok(())
        })
    }
    pub fn set_reaction(
        &mut self,
        post: &PostId,
        selected: Option<ReactionKind>,
    ) -> Result<(), FeedError> {
        self.mutate(|s| available_mut(s, post)?.reactions.select(selected))
    }
    pub fn toggle_reaction(&mut self, post: &PostId, kind: ReactionKind) -> Result<(), FeedError> {
        let selected = available(&self.snapshot, post)?.reactions.selected;
        self.set_reaction(
            post,
            if selected == Some(kind) {
                None
            } else {
                Some(kind)
            },
        )
    }
    pub fn set_comment_reaction(
        &mut self,
        post: &PostId,
        comment: &CommentId,
        selected: Option<ReactionKind>,
    ) -> Result<(), FeedError> {
        self.mutate(|s| {
            let value = comment_mut(available_mut(s, post)?, comment)?;
            require_live_comment(value)?;
            value.reactions.select(selected)
        })
    }
    pub fn set_bookmark(&mut self, post: &PostId, value: bool) -> Result<(), FeedError> {
        self.mutate(|s| {
            if value {
                available(s, post)?;
                s.preferences.bookmarks.insert(post.clone());
            } else {
                if !s.posts.contains_key(post) {
                    return Err(FeedError::NotFound);
                }
                s.preferences.bookmarks.remove(post);
                for collection in s.collections.values_mut() {
                    collection.posts.remove(post);
                }
            }
            Ok(())
        })
    }
    pub fn follow_author(&mut self, author: ActorId, value: bool) -> Result<(), FeedError> {
        self.mutate(|s| {
            if author == s.actor_id {
                return Err(FeedError::InvalidInput("cannot follow self"));
            }
            set_member(&mut s.preferences.followed_authors, author, value);
            Ok(())
        })
    }
    pub fn follow_community(&mut self, community: String, value: bool) -> Result<(), FeedError> {
        require_nonempty(&community, "empty community")?;
        self.mutate(|s| {
            set_member(&mut s.preferences.followed_communities, community, value);
            Ok(())
        })
    }
    pub fn set_hidden(&mut self, post: PostId, value: bool) -> Result<(), FeedError> {
        self.mutate(|s| {
            if !s.posts.contains_key(&post) {
                return Err(FeedError::NotFound);
            }
            set_member(&mut s.preferences.hidden_posts, post, value);
            Ok(())
        })
    }
    pub fn block_author(&mut self, author: ActorId, value: bool) -> Result<(), FeedError> {
        self.mutate(|s| {
            if author == s.actor_id {
                return Err(FeedError::InvalidInput("cannot block self"));
            }
            set_member(&mut s.preferences.blocked_authors, author, value);
            Ok(())
        })
    }
    pub fn set_interests(&mut self, interests: BTreeSet<String>) -> Result<(), FeedError> {
        for item in &interests {
            require_nonempty(item, "empty interest")?;
        }
        self.mutate(|s| {
            s.preferences.interests = interests;
            Ok(())
        })
    }

    pub fn create_collection(&mut self, id: CollectionId, title: String) -> Result<(), FeedError> {
        require_nonempty(&title, "empty collection title")?;
        self.mutate(|s| {
            if s.collections.contains_key(&id) {
                return Err(FeedError::Conflict);
            }
            s.collections.insert(
                id.clone(),
                Collection {
                    id,
                    title,
                    posts: BTreeSet::new(),
                    extensions: Extensions::new(),
                },
            );
            Ok(())
        })
    }
    pub fn rename_collection(&mut self, id: &CollectionId, title: String) -> Result<(), FeedError> {
        require_nonempty(&title, "empty collection title")?;
        self.mutate(|s| {
            s.collections.get_mut(id).ok_or(FeedError::NotFound)?.title = title;
            Ok(())
        })
    }
    pub fn delete_collection(&mut self, id: &CollectionId) -> Result<(), FeedError> {
        self.mutate(|s| {
            s.collections.remove(id).ok_or(FeedError::NotFound)?;
            Ok(())
        })
    }
    pub fn set_collection_post(
        &mut self,
        collection: &CollectionId,
        post: PostId,
        included: bool,
    ) -> Result<(), FeedError> {
        self.mutate(|s| {
            if included {
                available(s, &post)?;
            }
            let target = s
                .collections
                .get_mut(collection)
                .ok_or(FeedError::NotFound)?;
            if included {
                target.posts.insert(post.clone());
                s.preferences.bookmarks.insert(post);
            } else {
                target.posts.remove(&post);
            }
            Ok(())
        })
    }

    pub fn draft_slot(&self, post: &PostId) -> Option<&DraftSlot> {
        self.snapshot.comment_drafts.get(post)
    }
    pub fn draft_revision(&self, post: &PostId) -> u64 {
        self.draft_slot(post).map_or(0, |s| s.revision)
    }
    /// Callers retain the returned revision. A stale write fails rather than
    /// overwriting a newer editor, cleared slot or submitted comment.
    pub fn save_comment_draft(
        &mut self,
        post: &PostId,
        expected: u64,
        draft: Option<CommentDraft>,
    ) -> Result<u64, FeedError> {
        self.mutate(|s| {
            available(s, post)?;
            if s.comment_drafts.get(post).map_or(0, |slot| slot.revision) != expected {
                return Err(FeedError::StaleDraft);
            }
            if let Some(draft) = &draft {
                if s.posts
                    .values()
                    .any(|p| p.comments.iter().any(|c| c.id == draft.id))
                {
                    return Err(FeedError::Conflict);
                }
                if s.comment_drafts.iter().any(|(id, slot)| {
                    id != post && slot.draft.as_ref().is_some_and(|d| d.id == draft.id)
                }) {
                    return Err(FeedError::Conflict);
                }
                if s.comment_drafts
                    .values()
                    .filter(|slot| slot.draft.is_some())
                    .count()
                    >= 20
                    && s.comment_drafts
                        .get(post)
                        .is_none_or(|slot| slot.draft.is_none())
                {
                    return Err(FeedError::InvalidInput("at most 20 active comment drafts"));
                }
            }
            let mut draft = draft;
            if let (Some(old), Some(incoming)) = (
                s.comment_drafts
                    .get(post)
                    .and_then(|slot| slot.draft.as_ref()),
                draft.as_mut(),
            ) {
                if old.id == incoming.id {
                    retain_extensions(&old.extensions, &mut incoming.extensions);
                    retain_extensions(&old.body.extensions, &mut incoming.body.extensions);
                    retain_media_metadata(&old.body.media, &mut incoming.body.media);
                }
            }
            let slot = s.comment_drafts.entry(post.clone()).or_default();
            if slot.revision != expected {
                return Err(FeedError::StaleDraft);
            }
            if slot.draft != draft || draft.is_none() {
                slot.revision = increment(slot.revision)?;
                slot.draft = draft;
            }
            Ok(slot.revision)
        })
    }
    /// The durable draft is the payload; no second, potentially stale text value
    /// is accepted. Creating the comment and clearing the slot is one mutation.
    pub fn submit_comment(
        &mut self,
        post: &PostId,
        expected_draft_revision: u64,
        author: Author,
        at_ms: i64,
    ) -> Result<CommentId, FeedError> {
        self.mutate(|s| {
            require_owner(&author.id, &s.actor_id)?;
            let parent = available(s, post)?;
            let slot = s.comment_drafts.get(post).ok_or(FeedError::StaleDraft)?;
            if slot.revision != expected_draft_revision {
                return Err(FeedError::StaleDraft);
            }
            let draft = slot.draft.clone().ok_or(FeedError::StaleDraft)?;
            if !draft.body.has_content() {
                return Err(FeedError::InvalidInput("empty comment"));
            }
            if s.posts
                .values()
                .any(|p| p.comments.iter().any(|c| c.id == draft.id))
            {
                return Err(FeedError::Conflict);
            }
            let quote = if let Some(id) = &draft.reply_to {
                let source = parent
                    .comments
                    .iter()
                    .find(|c| &c.id == id)
                    .ok_or(FeedError::NotFound)?;
                require_live_comment(source)?;
                Some(Quote {
                    comment_id: source.id.clone(),
                    source_revision: source.revision,
                    author: source.author.clone(),
                    text: source.body.text.clone(),
                    extensions: Extensions::new(),
                })
            } else {
                None
            };
            let id = draft.id;
            let mut comment = Comment::new(id.clone(), author, at_ms, draft.body);
            comment.reply = quote;
            // Preserve draft metadata in its own namespace without allowing it
            // to collide with canonical comment fields.
            if !draft.extensions.is_empty() {
                comment.extensions.insert(
                    "draft_metadata".into(),
                    serde_json::to_value(draft.extensions).map_err(json_error)?,
                );
            }
            s.posts
                .get_mut(post)
                .ok_or(FeedError::NotFound)?
                .comments
                .push(comment);
            let slot = s
                .comment_drafts
                .get_mut(post)
                .ok_or(FeedError::StaleDraft)?;
            slot.revision = increment(slot.revision)?;
            slot.draft = None;
            Ok(id)
        })
    }
    pub fn edit_comment(
        &mut self,
        post: &PostId,
        comment: &CommentId,
        expected_revision: u64,
        text: String,
        at_ms: i64,
    ) -> Result<(), FeedError> {
        self.mutate(|s| {
            let actor = s.actor_id.clone();
            let value = comment_mut(available_mut(s, post)?, comment)?;
            require_live_comment(value)?;
            require_owner(&value.author.id, &actor)?;
            if value.revision != expected_revision {
                return Err(FeedError::Conflict);
            }
            if text.trim().is_empty() && value.body.media.is_empty() {
                return Err(FeedError::InvalidInput("empty comment"));
            }
            if value.body.text != text {
                require_time(at_ms, value.created_at_ms)?;
                value.revision = increment(value.revision)?;
                value.body.text = text;
                value.edited_at_ms = Some(at_ms);
            }
            Ok(())
        })
    }
    pub fn delete_comment(
        &mut self,
        post: &PostId,
        comment: &CommentId,
        expected_revision: u64,
        at_ms: i64,
    ) -> Result<(), FeedError> {
        self.mutate(|s| {
            let actor = s.actor_id.clone();
            let value = comment_mut(available_mut(s, post)?, comment)?;
            require_owner(&value.author.id, &actor)?;
            if value.revision != expected_revision {
                return Err(FeedError::Conflict);
            }
            if value.deleted_at_ms.is_none() {
                require_time(at_ms, value.created_at_ms)?;
                value.revision = increment(value.revision)?;
                value.deleted_at_ms = Some(at_ms);
                value.body.text.clear();
                value.body.media.clear();
                value.reactions.totals.clear();
                value.reactions.selected = None;
            }
            Ok(())
        })
    }

    pub fn set_read_position(
        &mut self,
        mode: FeedMode,
        post: Option<PostId>,
    ) -> Result<(), FeedError> {
        self.mutate(|s| {
            if let Some(post) = post {
                let value = available(s, &post)?;
                if !matches(
                    s,
                    value,
                    &FeedQuery {
                        mode,
                        ..FeedQuery::default()
                    },
                ) {
                    return Err(FeedError::NotFound);
                }
                s.preferences.reading.insert(mode, post);
            } else {
                s.preferences.reading.remove(&mode);
            }
            Ok(())
        })
    }
    pub fn read_position(&self, mode: FeedMode) -> Option<&PostId> {
        self.snapshot.preferences.reading.get(&mode).filter(|id| {
            self.snapshot.posts.get(*id).is_some_and(|p| {
                matches(
                    &self.snapshot,
                    p,
                    &FeedQuery {
                        mode,
                        ..FeedQuery::default()
                    },
                )
            })
        })
    }
    pub fn set_comment_position(
        &mut self,
        post: &PostId,
        comment: Option<CommentId>,
    ) -> Result<(), FeedError> {
        self.mutate(|s| {
            let value = available(s, post)?;
            if let Some(comment) = comment {
                if !value.comments.iter().any(|c| c.id == comment) {
                    return Err(FeedError::NotFound);
                }
                s.preferences.comment_reading.insert(post.clone(), comment);
            } else {
                s.preferences.comment_reading.remove(post);
            }
            Ok(())
        })
    }

    pub fn page(
        &self,
        query: &FeedQuery,
        cursor: Option<&PageCursor>,
        limit: usize,
    ) -> Result<FeedPage, FeedError> {
        if limit == 0 || limit > 1000 {
            return Err(FeedError::InvalidInput("page size must be 1...1000"));
        }
        if let Some(id) = &query.collection {
            if !self.snapshot.collections.contains_key(id) {
                return Err(FeedError::NotFound);
            }
        }
        let offset = if let Some(cursor) = cursor {
            if cursor.account != self.snapshot.account_id
                || cursor.actor != self.snapshot.actor_id
                || cursor.revision != self.snapshot.revision
                || &cursor.query != query
            {
                return Err(FeedError::StaleCursor);
            }
            cursor.offset
        } else {
            0
        };
        let mut posts: Vec<_> = self
            .snapshot
            .posts
            .values()
            .filter(|p| matches(&self.snapshot, p, query))
            .collect();
        let interest = |p: &Post| {
            query.mode == FeedMode::ForYou
                && p.content
                    .category
                    .as_ref()
                    .is_some_and(|c| self.snapshot.preferences.interests.contains(c))
        };
        posts.sort_by(|a, b| {
            interest(b)
                .cmp(&interest(a))
                .then_with(|| b.created_at_ms.cmp(&a.created_at_ms))
                .then_with(|| b.id.cmp(&a.id))
        });
        if offset > posts.len() {
            return Err(FeedError::StaleCursor);
        }
        let end = offset.saturating_add(limit).min(posts.len());
        let next = (end < posts.len()).then(|| PageCursor {
            account: self.snapshot.account_id.clone(),
            actor: self.snapshot.actor_id.clone(),
            revision: self.snapshot.revision,
            query: query.clone(),
            offset: end,
        });
        Ok(FeedPage {
            posts: posts[offset..end].iter().map(|p| (*p).clone()).collect(),
            next,
        })
    }

    pub fn forward_post(&self, id: &PostId) -> Result<ForwardSnapshot, FeedError> {
        let post = available(&self.snapshot, id)?;
        Ok(ForwardSnapshot {
            poll: post.content.poll.as_ref().map(Poll::definition),
            account_id: self.snapshot.account_id.clone(),
            post_id: id.clone(),
            post_revision: post.revision,
            post_author: post.author.clone(),
            post_title: post.content.title.clone(),
            comment_id: None,
            comment_revision: None,
            author: post.author.clone(),
            text: post.content.text.clone(),
            media: post.content.media.clone(),
            reply: None,
            source_extensions: post.extensions.clone(),
            content_extensions: post.content.extensions.clone(),
        })
    }
    pub fn forward_comment(
        &self,
        post_id: &PostId,
        id: &CommentId,
    ) -> Result<ForwardSnapshot, FeedError> {
        let post = available(&self.snapshot, post_id)?;
        let comment = post
            .comments
            .iter()
            .find(|c| &c.id == id)
            .ok_or(FeedError::NotFound)?;
        require_live_comment(comment)?;
        Ok(ForwardSnapshot {
            poll: None,
            account_id: self.snapshot.account_id.clone(),
            post_id: post_id.clone(),
            post_revision: post.revision,
            post_author: post.author.clone(),
            post_title: post.content.title.clone(),
            comment_id: Some(id.clone()),
            comment_revision: Some(comment.revision),
            author: comment.author.clone(),
            text: comment.body.text.clone(),
            media: comment.body.media.clone(),
            reply: comment.reply.clone(),
            source_extensions: comment.extensions.clone(),
            content_extensions: comment.body.extensions.clone(),
        })
    }
    pub fn validate_forward(&self, snapshot: &ForwardSnapshot) -> Result<(), FeedError> {
        if snapshot.account_id != self.snapshot.account_id {
            return Err(FeedError::AccountMismatch);
        }
        let current = match &snapshot.comment_id {
            Some(id) => self.forward_comment(&snapshot.post_id, id)?,
            None => self.forward_post(&snapshot.post_id)?,
        };
        if &current == snapshot {
            Ok(())
        } else {
            Err(FeedError::Conflict)
        }
    }

    pub fn post_draft_slot(&self) -> &PostDraftSlot {
        &self.snapshot.post_draft
    }
    pub fn post_draft_revision(&self) -> u64 {
        self.snapshot.post_draft.revision
    }
    pub fn save_post_draft(
        &mut self,
        expected: u64,
        draft: Option<PostDraft>,
    ) -> Result<u64, FeedError> {
        self.mutate(|s| {
            if s.post_draft.revision != expected {
                return Err(FeedError::StaleDraft);
            }
            if draft.as_ref().is_some_and(|d| s.posts.contains_key(&d.id)) {
                return Err(FeedError::Conflict);
            }
            let mut draft = draft;
            if let (Some(old), Some(incoming)) = (&s.post_draft.draft, draft.as_mut()) {
                if old.id == incoming.id {
                    retain_extensions(&old.extensions, &mut incoming.extensions);
                    merge_content_metadata(&old.content, &mut incoming.content);
                }
            }
            if s.post_draft.draft != draft || draft.is_none() {
                s.post_draft.revision = increment(s.post_draft.revision)?;
                s.post_draft.draft = draft;
            }
            Ok(s.post_draft.revision)
        })
    }
    pub fn publish_draft(
        &mut self,
        expected: u64,
        author: Author,
        at_ms: i64,
    ) -> Result<PostId, FeedError> {
        self.mutate(|s| {
            require_owner(&author.id, &s.actor_id)?;
            if s.post_draft.revision != expected {
                return Err(FeedError::StaleDraft);
            }
            let draft = s.post_draft.draft.clone().ok_or(FeedError::StaleDraft)?;
            if !draft.content.has_content() {
                return Err(FeedError::InvalidInput("empty post"));
            }
            if s.posts.contains_key(&draft.id) {
                return Err(FeedError::Conflict);
            }
            let id = draft.id;
            let mut post = Post::new(id.clone(), author, at_ms, draft.content);
            if !draft.extensions.is_empty() {
                post.extensions.insert(
                    "draft_metadata".into(),
                    serde_json::to_value(draft.extensions).map_err(json_error)?,
                );
            }
            s.posts.insert(id.clone(), post);
            s.post_draft.revision = increment(s.post_draft.revision)?;
            s.post_draft.draft = None;
            Ok(id)
        })
    }
    pub fn set_poll_vote(
        &mut self,
        post_id: &PostId,
        selected: Option<PollOptionId>,
    ) -> Result<(), FeedError> {
        self.mutate(|s| {
            let poll = available_mut(s, post_id)?
                .content
                .poll
                .as_mut()
                .ok_or(FeedError::NotFound)?;
            if poll.closed_at_ms.is_some() {
                return Err(FeedError::PollClosed);
            }
            if selected
                .as_ref()
                .is_some_and(|id| !poll.options.iter().any(|o| &o.id == id))
            {
                return Err(FeedError::NotFound);
            }
            if poll.selected == selected {
                return Ok(());
            }
            if let Some(previous) = &poll.selected {
                let option = poll
                    .options
                    .iter_mut()
                    .find(|o| &o.id == previous)
                    .ok_or(FeedError::Conflict)?;
                option.votes = option.votes.checked_sub(1).ok_or(FeedError::Conflict)?;
            }
            if let Some(next) = &selected {
                let option = poll
                    .options
                    .iter_mut()
                    .find(|o| &o.id == next)
                    .ok_or(FeedError::NotFound)?;
                option.votes = increment(option.votes)?;
            }
            poll.selected = selected;
            Ok(())
        })
    }
    pub fn close_poll(
        &mut self,
        post_id: &PostId,
        expected_revision: u64,
        at_ms: i64,
    ) -> Result<(), FeedError> {
        self.mutate(|s| {
            let actor = s.actor_id.clone();
            let post = available_mut(s, post_id)?;
            require_owner(&post.author.id, &actor)?;
            if post.revision != expected_revision {
                return Err(FeedError::Conflict);
            }
            let poll = post.content.poll.as_mut().ok_or(FeedError::NotFound)?;
            if poll.closed_at_ms.is_none() {
                require_time(at_ms, post.created_at_ms)?;
                poll.closed_at_ms = Some(at_ms);
                post.revision = increment(post.revision)?;
            }
            Ok(())
        })
    }

    fn mutate<T>(
        &mut self,
        operation: impl FnOnce(&mut FeedSnapshot) -> Result<T, FeedError>,
    ) -> Result<T, FeedError> {
        let mut next = self.snapshot.clone();
        let result = operation(&mut next)?;
        invalidate_read_positions(&mut next);
        validate(&next)?;
        if next != self.snapshot {
            next.revision = increment(self.snapshot.revision)?;
            self.snapshot = next;
        }
        Ok(result)
    }
}

fn increment(value: u64) -> Result<u64, FeedError> {
    value.checked_add(1).ok_or(FeedError::CounterExhausted)
}
fn require_owner(author: &ActorId, actor: &ActorId) -> Result<(), FeedError> {
    if author == actor {
        Ok(())
    } else {
        Err(FeedError::PermissionDenied)
    }
}
fn require_time(at: i64, created: i64) -> Result<(), FeedError> {
    if at >= created {
        Ok(())
    } else {
        Err(FeedError::InvalidInput("timestamp precedes creation"))
    }
}
fn require_nonempty(value: &str, reason: &'static str) -> Result<(), FeedError> {
    if value.trim().is_empty() {
        Err(FeedError::InvalidInput(reason))
    } else {
        Ok(())
    }
}
fn set_member<T: Ord>(set: &mut BTreeSet<T>, value: T, included: bool) {
    if included {
        set.insert(value);
    } else {
        set.remove(&value);
    }
}
fn available<'a>(s: &'a FeedSnapshot, id: &PostId) -> Result<&'a Post, FeedError> {
    let post = s.posts.get(id).ok_or(FeedError::NotFound)?;
    if post.deleted_at_ms.is_some() {
        return Err(FeedError::DeletedSource);
    }
    if s.preferences.hidden_posts.contains(id)
        || s.preferences.blocked_authors.contains(&post.author.id)
    {
        return Err(FeedError::NotFound);
    }
    Ok(post)
}
fn available_mut<'a>(s: &'a mut FeedSnapshot, id: &PostId) -> Result<&'a mut Post, FeedError> {
    available(s, id)?;
    s.posts.get_mut(id).ok_or(FeedError::NotFound)
}
fn comment_mut<'a>(post: &'a mut Post, id: &CommentId) -> Result<&'a mut Comment, FeedError> {
    post.comments
        .iter_mut()
        .find(|c| &c.id == id)
        .ok_or(FeedError::NotFound)
}
fn require_live_comment(comment: &Comment) -> Result<(), FeedError> {
    if comment.deleted_at_ms.is_some() {
        Err(FeedError::DeletedSource)
    } else {
        Ok(())
    }
}
fn matches(s: &FeedSnapshot, post: &Post, q: &FeedQuery) -> bool {
    let p = &s.preferences;
    if available(s, &post.id).is_err() {
        return false;
    }
    if q.mode == FeedMode::Following
        && !p.followed_authors.contains(&post.author.id)
        && !post
            .content
            .community_id
            .as_ref()
            .is_some_and(|id| p.followed_communities.contains(id))
    {
        return false;
    }
    if q.author.as_ref().is_some_and(|id| id != &post.author.id)
        || q.category
            .as_ref()
            .is_some_and(|id| Some(id) != post.content.category.as_ref())
        || (q.saved_only && !p.bookmarks.contains(&post.id))
        || q.collection.as_ref().is_some_and(|id| {
            !s.collections
                .get(id)
                .is_some_and(|c| c.posts.contains(&post.id))
        })
    {
        return false;
    }
    if q.tag.as_ref().is_some_and(|tag| {
        !post
            .content
            .tags
            .iter()
            .any(|t| t.to_lowercase() == tag.to_lowercase())
    }) {
        return false;
    }
    let term = q.search.trim().to_lowercase();
    term.is_empty()
        || [
            &post.content.title,
            &post.content.text,
            &post.author.display_name,
        ]
        .into_iter()
        .chain(post.content.tags.iter())
        .any(|value| value.to_lowercase().contains(&term))
}
fn invalidate_read_positions(s: &mut FeedSnapshot) {
    let keep: BTreeMap<_, _> = s
        .preferences
        .reading
        .iter()
        .filter(|(mode, id)| {
            s.posts.get(*id).is_some_and(|p| {
                matches(
                    s,
                    p,
                    &FeedQuery {
                        mode: **mode,
                        ..FeedQuery::default()
                    },
                )
            })
        })
        .map(|(mode, id)| (*mode, id.clone()))
        .collect();
    s.preferences.reading = keep;
    let keep: BTreeMap<_, _> = s
        .preferences
        .comment_reading
        .iter()
        .filter(|(post, comment)| {
            available(s, post).is_ok_and(|p| p.comments.iter().any(|c| &c.id == *comment))
        })
        .map(|(post, comment)| (post.clone(), comment.clone()))
        .collect();
    s.preferences.comment_reading = keep;
}

fn extra(fields: &Extensions, reserved: &[&str]) -> Result<(), FeedError> {
    if fields.keys().any(|key| reserved.contains(&key.as_str())) {
        Err(FeedError::InvalidInput(
            "extension collides with a canonical field",
        ))
    } else {
        Ok(())
    }
}
fn author(value: &Author) -> Result<(), FeedError> {
    extra(&value.extensions, &["id", "display_name"])
}
fn media(values: &[MediaRef], account: &AccountId) -> Result<(), FeedError> {
    let mut ids = BTreeSet::new();
    for value in values {
        if &value.account_id != account {
            return Err(FeedError::AccountMismatch);
        }
        if !ids.insert(&value.id) {
            return Err(FeedError::Conflict);
        }
        require_nonempty(&value.kind, "empty media kind")?;
        extra(&value.extensions, &["id", "account_id", "kind"])?;
    }
    Ok(())
}
fn reactions(value: &Reactions) -> Result<(), FeedError> {
    extra(&value.extensions, &["totals", "selected"])?;
    if value
        .selected
        .is_some_and(|k| value.totals.get(k.key()).copied().unwrap_or(0) == 0)
    {
        return Err(FeedError::InvalidInput("selected reaction has no count"));
    }
    for key in value.totals.keys() {
        require_nonempty(key, "empty reaction key")?;
    }
    Ok(())
}
fn comment_body(body: &CommentBody, account: &AccountId) -> Result<(), FeedError> {
    extra(&body.extensions, &["text", "media"])?;
    media(&body.media, account)
}
fn validate(s: &FeedSnapshot) -> Result<(), FeedError> {
    if s.version != SNAPSHOT_VERSION {
        return Err(FeedError::UnsupportedVersion(s.version));
    }
    extra(
        &s.extensions,
        &[
            "version",
            "revision",
            "account_id",
            "actor_id",
            "posts",
            "preferences",
            "collections",
            "comment_drafts",
            "post_draft",
        ],
    )?;
    let mut all_comments = BTreeSet::new();
    for (id, post) in &s.posts {
        if id != &post.id {
            return Err(FeedError::Conflict);
        }
        extra(
            &post.extensions,
            &[
                "id",
                "author",
                "created_at_ms",
                "edited_at_ms",
                "deleted_at_ms",
                "revision",
                "content",
                "comments",
                "reactions",
            ],
        )?;
        author(&post.author)?;
        reactions(&post.reactions)?;
        require_nonempty(&post.content.kind, "empty post kind")?;
        extra(
            &post.content.extensions,
            &[
                "poll",
                "kind",
                "title",
                "text",
                "tags",
                "category",
                "community_id",
                "media",
            ],
        )?;
        media(&post.content.media, &s.account_id)?;
        if let Some(poll) = &post.content.poll {
            validate_poll(poll, true)?;
            if let Some(at) = poll.closed_at_ms {
                require_time(at, post.created_at_ms)?;
            }
        }
        for value in post
            .content
            .tags
            .iter()
            .chain(post.content.category.iter())
            .chain(post.content.community_id.iter())
        {
            require_nonempty(value, "empty post filter value")?;
        }
        for at in [post.edited_at_ms, post.deleted_at_ms]
            .into_iter()
            .flatten()
        {
            require_time(at, post.created_at_ms)?;
        }
        let ids: BTreeSet<_> = post.comments.iter().map(|c| &c.id).collect();
        for comment in &post.comments {
            if !all_comments.insert(&comment.id) {
                return Err(FeedError::Conflict);
            }
            extra(
                &comment.extensions,
                &[
                    "id",
                    "author",
                    "created_at_ms",
                    "edited_at_ms",
                    "deleted_at_ms",
                    "revision",
                    "body",
                    "reply",
                    "reactions",
                ],
            )?;
            author(&comment.author)?;
            reactions(&comment.reactions)?;
            comment_body(&comment.body, &s.account_id)?;
            for at in [comment.edited_at_ms, comment.deleted_at_ms]
                .into_iter()
                .flatten()
            {
                require_time(at, comment.created_at_ms)?;
            }
            if let Some(quote) = &comment.reply {
                if !ids.contains(&quote.comment_id) || quote.comment_id == comment.id {
                    return Err(FeedError::InvalidInput(
                        "reply source must be another comment in the same post",
                    ));
                }
                extra(
                    &quote.extensions,
                    &["comment_id", "source_revision", "author", "text"],
                )?;
                author(&quote.author)?;
            }
        }
    }
    extra(&s.post_draft.extensions, &["revision", "draft"])?;
    if let Some(draft) = &s.post_draft.draft {
        if s.posts.contains_key(&draft.id) {
            return Err(FeedError::Conflict);
        }
        extra(&draft.extensions, &["id", "content"])?;
        validate_draft_content(&draft.content, &s.account_id)?;
    }
    let p = &s.preferences;
    extra(
        &p.extensions,
        &[
            "bookmarks",
            "followed_authors",
            "followed_communities",
            "hidden_posts",
            "blocked_authors",
            "interests",
            "reading",
            "comment_reading",
        ],
    )?;
    for id in p
        .bookmarks
        .iter()
        .chain(p.hidden_posts.iter())
        .chain(p.reading.values())
    {
        if !s.posts.contains_key(id) {
            return Err(FeedError::NotFound);
        }
    }
    for name in p.followed_communities.iter().chain(p.interests.iter()) {
        require_nonempty(name, "empty preference key")?;
    }
    for (post, comment) in &p.comment_reading {
        if !s
            .posts
            .get(post)
            .is_some_and(|p| p.comments.iter().any(|c| &c.id == comment))
        {
            return Err(FeedError::NotFound);
        }
    }
    for (id, collection) in &s.collections {
        if id != &collection.id {
            return Err(FeedError::Conflict);
        }
        require_nonempty(&collection.title, "empty collection title")?;
        extra(&collection.extensions, &["id", "title", "posts"])?;
        if collection
            .posts
            .iter()
            .any(|post| !s.posts.contains_key(post) || !p.bookmarks.contains(post))
        {
            return Err(FeedError::NotFound);
        }
    }
    let mut drafts = BTreeSet::new();
    for (post, slot) in &s.comment_drafts {
        let parent = s.posts.get(post).ok_or(FeedError::NotFound)?;
        extra(&slot.extensions, &["revision", "draft"])?;
        if let Some(draft) = &slot.draft {
            if parent.deleted_at_ms.is_some()
                || all_comments.contains(&draft.id)
                || !drafts.insert(&draft.id)
            {
                return Err(FeedError::Conflict);
            }
            extra(&draft.extensions, &["id", "body", "reply_to"])?;
            comment_body(&draft.body, &s.account_id)?;
            if draft
                .reply_to
                .as_ref()
                .is_some_and(|id| !parent.comments.iter().any(|c| &c.id == id))
            {
                return Err(FeedError::NotFound);
            }
        }
    }
    Ok(())
}
fn json_error(error: serde_json::Error) -> FeedError {
    FeedError::InvalidSnapshot(error.to_string())
}

/// Validation-only pass. Keeping no scalar value avoids precision conversion;
/// the second serde_json pass retains arbitrary-precision extension numbers.
struct UniqueJson;
impl<'de> Deserialize<'de> for UniqueJson {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct UniqueVisitor;
        impl<'de> Visitor<'de> for UniqueVisitor {
            type Value = UniqueJson;
            fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
                f.write_str("JSON with unique object keys")
            }
            fn visit_bool<E>(self, _: bool) -> Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_i64<E>(self, _: i64) -> Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_u64<E>(self, _: u64) -> Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_f64<E>(self, _: f64) -> Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_str<E>(self, _: &str) -> Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_string<E>(self, _: String) -> Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_unit<E>(self) -> Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_none<E>(self) -> Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<UniqueJson, A::Error> {
                while seq.next_element::<UniqueJson>()?.is_some() {}
                Ok(UniqueJson)
            }
            fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<UniqueJson, A::Error> {
                let mut keys = BTreeSet::new();
                while let Some(key) = map.next_key::<String>()? {
                    if !keys.insert(key) {
                        return Err(serde::de::Error::custom("duplicate JSON object key"));
                    }
                    map.next_value::<UniqueJson>()?;
                }
                Ok(UniqueJson)
            }
        }
        deserializer.deserialize_any(UniqueVisitor)
    }
}

fn retain_extensions(old: &Extensions, next: &mut Extensions) {
    for (key, value) in old {
        next.entry(key.clone()).or_insert_with(|| value.clone());
    }
}
fn retain_media_metadata(old: &[MediaRef], next: &mut [MediaRef]) {
    for media in next {
        if let Some(previous) = old
            .iter()
            .find(|m| m.id == media.id && m.account_id == media.account_id)
        {
            retain_extensions(&previous.extensions, &mut media.extensions);
        }
    }
}
fn merge_content_metadata(old: &PostContent, next: &mut PostContent) {
    retain_extensions(&old.extensions, &mut next.extensions);
    retain_media_metadata(&old.media, &mut next.media);
    if let (Some(previous), Some(poll)) = (&old.poll, &mut next.poll) {
        if previous.id == poll.id {
            retain_extensions(&previous.extensions, &mut poll.extensions);
            for option in &mut poll.options {
                if let Some(old_option) = previous.options.iter().find(|o| o.id == option.id) {
                    retain_extensions(&old_option.extensions, &mut option.extensions);
                }
            }
        }
    }
}
fn validate_poll(poll: &Poll, published: bool) -> Result<(), FeedError> {
    extra(
        &poll.extensions,
        &["id", "question", "options", "selected", "closed_at_ms"],
    )?;
    if poll.options.len() > 10 {
        return Err(FeedError::InvalidInput("poll has more than ten options"));
    }
    let mut ids = BTreeSet::new();
    let mut texts = BTreeSet::new();
    for option in &poll.options {
        if !ids.insert(&option.id) {
            return Err(FeedError::Conflict);
        }
        extra(&option.extensions, &["id", "text", "votes"])?;
        if published {
            require_nonempty(&option.text, "empty poll option")?;
            if !texts.insert(option.text.trim().to_lowercase()) {
                return Err(FeedError::InvalidInput("duplicate poll option"));
            }
        } else if option.votes != 0 {
            return Err(FeedError::InvalidInput("draft poll has vote counts"));
        }
    }
    if published {
        require_nonempty(&poll.question, "empty poll question")?;
        if poll.options.len() < 2 {
            return Err(FeedError::InvalidInput("poll needs at least two options"));
        }
        if poll
            .selected
            .as_ref()
            .is_some_and(|id| !poll.options.iter().any(|o| &o.id == id && o.votes > 0))
        {
            return Err(FeedError::InvalidInput("selected poll option has no vote"));
        }
    } else if poll.selected.is_some() || poll.closed_at_ms.is_some() {
        return Err(FeedError::InvalidInput(
            "draft poll is already selected or closed",
        ));
    }
    poll.total_votes()?;
    Ok(())
}
fn validate_draft_content(content: &PostContent, account: &AccountId) -> Result<(), FeedError> {
    extra(
        &content.extensions,
        &[
            "poll",
            "kind",
            "title",
            "text",
            "tags",
            "category",
            "community_id",
            "media",
        ],
    )?;
    require_nonempty(&content.kind, "empty post kind")?;
    media(&content.media, account)?;
    for value in content
        .tags
        .iter()
        .chain(content.category.iter())
        .chain(content.community_id.iter())
    {
        require_nonempty(value, "empty post filter value")?;
    }
    if let Some(poll) = &content.poll {
        validate_poll(poll, false)?;
    }
    Ok(())
}
