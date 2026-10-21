use serde::{Deserialize, Deserializer, Serialize, Serializer};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};
use std::fmt;

pub const SNAPSHOT_VERSION: u32 = 1;
pub type Extensions = BTreeMap<String, Value>;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FeedError {
    InvalidIdentifier,
    InvalidInput(&'static str),
    InvalidSnapshot(String),
    UnsupportedVersion(u32),
    AccountMismatch,
    ActorMismatch,
    NotFound,
    PermissionDenied,
    DeletedSource,
    Conflict,
    StaleDraft,
    StaleCursor,
    CounterExhausted,
    PollClosed,
}
impl fmt::Display for FeedError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidIdentifier => f.write_str("invalid Feed identifier"),
            Self::InvalidInput(reason) => write!(f, "invalid Feed input: {reason}"),
            Self::InvalidSnapshot(reason) => write!(f, "invalid Feed snapshot: {reason}"),
            Self::UnsupportedVersion(v) => write!(f, "unsupported Feed snapshot version {v}"),
            Self::AccountMismatch => f.write_str("Feed account mismatch"),
            Self::ActorMismatch => f.write_str("Feed actor mismatch"),
            Self::NotFound => f.write_str("Feed record not found"),
            Self::PermissionDenied => f.write_str("Feed operation not permitted"),
            Self::DeletedSource => f.write_str("Feed source was deleted"),
            Self::Conflict => f.write_str("Feed record conflicts with current state"),
            Self::StaleDraft => f.write_str("Feed draft revision changed"),
            Self::StaleCursor => {
                f.write_str("Feed page cursor is stale or belongs to another query")
            }
            Self::CounterExhausted => f.write_str("Feed counter exhausted"),
            Self::PollClosed => f.write_str("Feed poll is closed"),
        }
    }
}
impl std::error::Error for FeedError {}

macro_rules! identifier {
    ($name:ident) => {
        #[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
        pub struct $name(String);
        impl $name {
            pub fn new(value: impl Into<String>) -> Result<Self, FeedError> {
                let value = value.into();
                if value.trim().is_empty()
                    || value.len() > 256
                    || value.chars().any(char::is_control)
                {
                    return Err(FeedError::InvalidIdentifier);
                }
                Ok(Self(value))
            }
            pub fn as_str(&self) -> &str {
                &self.0
            }
        }
        impl Serialize for $name {
            fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
                serializer.serialize_str(&self.0)
            }
        }
        impl<'de> Deserialize<'de> for $name {
            fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
                Self::new(String::deserialize(deserializer)?).map_err(serde::de::Error::custom)
            }
        }
    };
}
identifier!(AccountId);
identifier!(ActorId);
identifier!(PostId);
identifier!(CommentId);
identifier!(MediaId);
identifier!(CollectionId);
identifier!(PollId);
identifier!(PollOptionId);

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Author {
    pub id: ActorId,
    pub display_name: String,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl Author {
    pub fn new(id: ActorId, display_name: impl Into<String>) -> Self {
        Self {
            id,
            display_name: display_name.into(),
            extensions: Extensions::new(),
        }
    }
}

/// No URL/path or file access is implied by this account-scoped reference.
/// Import adapters may retain legacy descriptors as opaque extension data.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MediaRef {
    pub id: MediaId,
    pub account_id: AccountId,
    pub kind: String,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl MediaRef {
    pub fn new(id: MediaId, account_id: AccountId, kind: impl Into<String>) -> Self {
        Self {
            id,
            account_id,
            kind: kind.into(),
            extensions: Extensions::new(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PostContent {
    #[serde(default)]
    pub poll: Option<Poll>,
    pub kind: String,
    pub title: String,
    pub text: String,
    #[serde(default)]
    pub tags: Vec<String>,
    pub category: Option<String>,
    pub community_id: Option<String>,
    #[serde(default)]
    pub media: Vec<MediaRef>,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl PostContent {
    pub fn text(text: impl Into<String>) -> Self {
        Self {
            poll: None,
            kind: "text".into(),
            title: String::new(),
            text: text.into(),
            tags: vec![],
            category: None,
            community_id: None,
            media: vec![],
            extensions: Extensions::new(),
        }
    }
    pub(crate) fn has_content(&self) -> bool {
        !self.text.trim().is_empty()
            || !self.title.trim().is_empty()
            || !self.media.is_empty()
            || self.poll.is_some()
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CommentBody {
    pub text: String,
    #[serde(default)]
    pub media: Vec<MediaRef>,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl CommentBody {
    pub fn text(text: impl Into<String>) -> Self {
        Self {
            text: text.into(),
            ..Self::default()
        }
    }
    pub(crate) fn has_content(&self) -> bool {
        !self.text.trim().is_empty() || !self.media.is_empty()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReactionKind {
    Heart,
    ThumbsUp,
    Fire,
    Laugh,
    Wow,
}
impl ReactionKind {
    pub fn key(self) -> &'static str {
        match self {
            Self::Heart => "heart",
            Self::ThumbsUp => "thumbs_up",
            Self::Fire => "fire",
            Self::Laugh => "laugh",
            Self::Wow => "wow",
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Reactions {
    /// Unknown reaction aggregate keys are retained; this engine can select only
    /// its explicit supported kinds. Counts describe a snapshot, not delivery.
    #[serde(default)]
    pub totals: BTreeMap<String, u64>,
    pub selected: Option<ReactionKind>,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl Reactions {
    pub(crate) fn select(&mut self, next: Option<ReactionKind>) -> Result<(), FeedError> {
        if self.selected == next {
            return Ok(());
        }
        if let Some(old) = self.selected {
            let count = self.totals.get_mut(old.key()).ok_or(FeedError::Conflict)?;
            *count = count.checked_sub(1).ok_or(FeedError::Conflict)?;
            if *count == 0 {
                self.totals.remove(old.key());
            }
        }
        if let Some(next) = next {
            let count = self.totals.entry(next.key().into()).or_default();
            *count = count.checked_add(1).ok_or(FeedError::CounterExhausted)?;
        }
        self.selected = next;
        Ok(())
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Quote {
    pub comment_id: CommentId,
    pub source_revision: u64,
    pub author: Author,
    pub text: String,
    #[serde(flatten)]
    pub extensions: Extensions,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Comment {
    pub id: CommentId,
    pub author: Author,
    pub created_at_ms: i64,
    pub edited_at_ms: Option<i64>,
    pub deleted_at_ms: Option<i64>,
    /// Content revision; reactions do not invalidate a source forward.
    pub revision: u64,
    pub body: CommentBody,
    pub reply: Option<Quote>,
    #[serde(default)]
    pub reactions: Reactions,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl Comment {
    pub fn new(id: CommentId, author: Author, created_at_ms: i64, body: CommentBody) -> Self {
        Self {
            id,
            author,
            created_at_ms,
            edited_at_ms: None,
            deleted_at_ms: None,
            revision: 1,
            body,
            reply: None,
            reactions: Reactions::default(),
            extensions: Extensions::new(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Post {
    pub id: PostId,
    pub author: Author,
    pub created_at_ms: i64,
    pub edited_at_ms: Option<i64>,
    pub deleted_at_ms: Option<i64>,
    /// Content revision; comment insertion/reactions do not change this value.
    pub revision: u64,
    pub content: PostContent,
    /// Source order is retained; comment IDs never depend on array indices.
    #[serde(default)]
    pub comments: Vec<Comment>,
    #[serde(default)]
    pub reactions: Reactions,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl Post {
    pub fn new(id: PostId, author: Author, created_at_ms: i64, content: PostContent) -> Self {
        Self {
            id,
            author,
            created_at_ms,
            edited_at_ms: None,
            deleted_at_ms: None,
            revision: 1,
            content,
            comments: vec![],
            reactions: Reactions::default(),
            extensions: Extensions::new(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CommentDraft {
    /// Becomes the submitted comment ID, so a late autosave cannot resurrect it.
    pub id: CommentId,
    pub body: CommentBody,
    pub reply_to: Option<CommentId>,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl CommentDraft {
    pub fn new(id: CommentId, body: CommentBody) -> Self {
        Self {
            id,
            body,
            reply_to: None,
            extensions: Extensions::new(),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DraftSlot {
    pub revision: u64,
    pub draft: Option<CommentDraft>,
    #[serde(flatten)]
    pub extensions: Extensions,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FeedMode {
    ForYou,
    Following,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Preferences {
    #[serde(default)]
    pub bookmarks: BTreeSet<PostId>,
    #[serde(default)]
    pub followed_authors: BTreeSet<ActorId>,
    #[serde(default)]
    pub followed_communities: BTreeSet<String>,
    #[serde(default)]
    pub hidden_posts: BTreeSet<PostId>,
    #[serde(default)]
    pub blocked_authors: BTreeSet<ActorId>,
    #[serde(default)]
    pub interests: BTreeSet<String>,
    #[serde(default)]
    pub reading: BTreeMap<FeedMode, PostId>,
    #[serde(default)]
    pub comment_reading: BTreeMap<PostId, CommentId>,
    #[serde(flatten)]
    pub extensions: Extensions,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Collection {
    pub id: CollectionId,
    pub title: String,
    #[serde(default)]
    pub posts: BTreeSet<PostId>,
    #[serde(flatten)]
    pub extensions: Extensions,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FeedSnapshot {
    pub version: u32,
    pub revision: u64,
    pub account_id: AccountId,
    pub actor_id: ActorId,
    #[serde(default)]
    pub posts: BTreeMap<PostId, Post>,
    #[serde(default)]
    pub preferences: Preferences,
    #[serde(default)]
    pub collections: BTreeMap<CollectionId, Collection>,
    /// Empty slots are retained to reject stale autosaves across restarts.
    #[serde(default)]
    pub comment_drafts: BTreeMap<PostId, DraftSlot>,
    #[serde(default)]
    pub post_draft: PostDraftSlot,
    #[serde(flatten)]
    pub extensions: Extensions,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FeedQuery {
    pub mode: FeedMode,
    pub search: String,
    pub author: Option<ActorId>,
    pub tag: Option<String>,
    pub category: Option<String>,
    pub saved_only: bool,
    pub collection: Option<CollectionId>,
}
impl Default for FeedQuery {
    fn default() -> Self {
        Self {
            mode: FeedMode::ForYou,
            search: String::new(),
            author: None,
            tag: None,
            category: None,
            saved_only: false,
            collection: None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PageCursor {
    pub(crate) account: AccountId,
    pub(crate) actor: ActorId,
    pub(crate) revision: u64,
    pub(crate) query: FeedQuery,
    pub(crate) offset: usize,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FeedPage {
    pub posts: Vec<Post>,
    pub next: Option<PageCursor>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ForwardSnapshot {
    #[serde(default)]
    pub poll: Option<ForwardPoll>,
    pub account_id: AccountId,
    pub post_id: PostId,
    pub post_revision: u64,
    pub post_author: Author,
    pub post_title: String,
    pub comment_id: Option<CommentId>,
    pub comment_revision: Option<u64>,
    pub author: Author,
    pub text: String,
    pub media: Vec<MediaRef>,
    pub reply: Option<Quote>,
    /// Source-only metadata, never the unsent draft slot.
    pub source_extensions: Extensions,
    pub content_extensions: Extensions,
}

/// A publication draft ID becomes its post ID on successful submission.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PostDraft {
    pub id: PostId,
    pub content: PostContent,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl PostDraft {
    pub fn new(id: PostId, content: PostContent) -> Self {
        Self {
            id,
            content,
            extensions: Extensions::new(),
        }
    }
}
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct PostDraftSlot {
    pub revision: u64,
    pub draft: Option<PostDraft>,
    #[serde(flatten)]
    pub extensions: Extensions,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PollOption {
    pub id: PollOptionId,
    pub text: String,
    pub votes: u64,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl PollOption {
    pub fn new(id: PollOptionId, text: impl Into<String>) -> Self {
        Self {
            id,
            text: text.into(),
            votes: 0,
            extensions: Extensions::new(),
        }
    }
}
/// Single choice matches the current product catalogue. No claim of server
/// voting or multi-choice support is made by this local aggregate model.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Poll {
    pub id: PollId,
    pub question: String,
    pub options: Vec<PollOption>,
    pub selected: Option<PollOptionId>,
    pub closed_at_ms: Option<i64>,
    #[serde(flatten)]
    pub extensions: Extensions,
}
impl Poll {
    pub fn new(id: PollId, question: impl Into<String>, options: Vec<PollOption>) -> Self {
        Self {
            id,
            question: question.into(),
            options,
            selected: None,
            closed_at_ms: None,
            extensions: Extensions::new(),
        }
    }
    pub fn total_votes(&self) -> Result<u64, FeedError> {
        self.options.iter().try_fold(0u64, |sum, option| {
            sum.checked_add(option.votes)
                .ok_or(FeedError::CounterExhausted)
        })
    }
    pub(crate) fn definition(&self) -> ForwardPoll {
        ForwardPoll {
            id: self.id.clone(),
            question: self.question.clone(),
            options: self
                .options
                .iter()
                .map(|o| ForwardPollOption {
                    id: o.id.clone(),
                    text: o.text.clone(),
                    extensions: o.extensions.clone(),
                })
                .collect(),
            closed_at_ms: self.closed_at_ms,
            extensions: self.extensions.clone(),
        }
    }
}
/// A forward preserves the poll definition without pretending that copied
/// counters or the local actor's choice are a live, votable server poll.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ForwardPoll {
    pub id: PollId,
    pub question: String,
    pub options: Vec<ForwardPollOption>,
    pub closed_at_ms: Option<i64>,
    #[serde(flatten)]
    pub extensions: Extensions,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ForwardPollOption {
    pub id: PollOptionId,
    pub text: String,
    #[serde(flatten)]
    pub extensions: Extensions,
}
