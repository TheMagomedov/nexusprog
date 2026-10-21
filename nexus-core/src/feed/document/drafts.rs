use super::{DocumentState, FeedError, helpers::*};
use serde_json::{Value, json};
use std::collections::BTreeSet;

const DRAFT_KEYS: &[&str] = &[
    "id",
    "kind",
    "category",
    "title",
    "body",
    "tags",
    "media",
    "community",
    "poll",
];
const COMMENT_DRAFT_KEYS: &[&str] = &[
    "id",
    "postID",
    "body",
    "media",
    "sticker",
    "voice",
    "replyToCommentID",
];

impl DocumentState {
    fn validate_draft(&self, d: &Value, publishing: bool) -> Result<Value, FeedError> {
        validate_draft_shape(d)?;
        valid_uuid(s(d, "id"))?;
        text(s(d, "title"), 140, false)?;
        text(s(d, "body"), 8000, false)?;
        if array(d, "tags").len() > 5
            || array(d, "tags").iter().any(|t| {
                t.as_str()
                    .is_none_or(|t| t.is_empty() || text(t, 32, false).is_err())
            })
        {
            return Err(invalid("Не больше 5 тем по 32 символа."));
        }
        let media = self.owned_media(&d["media"], 6)?;
        if present(d, "community")
            && !self.permits("editor", opt_s(&d["community"], "id"), opt_s(d, "category"))
        {
            return Err(FeedError::PermissionDenied);
        }
        if present(d, "poll") {
            let p = &d["poll"];
            valid_uuid(s(p, "id"))?;
            if publishing && s(d, "kind") != "poll"
                || array(p, "options").len() > 10
                || present(p, "selectedOptionID")
            {
                return Err(invalid("Некорректный опрос."));
            }
            text(s(p, "question"), 300, false)?;
            let mut ids = BTreeSet::new();
            let mut texts = BTreeSet::new();
            for o in array(p, "options") {
                valid_uuid(s(o, "id"))?;
                if !ids.insert(s(o, "id")) || o["voteCount"].as_i64() != Some(0) {
                    return Err(invalid("Некорректный вариант ответа."));
                }
                let value = text(s(o, "text"), 100, publishing)?;
                texts.insert(canonical_key(&value.to_lowercase()));
            }
            if publishing
                && (array(p, "options").len() < 2
                    || trim(s(p, "question")).is_empty()
                    || texts.len() != array(p, "options").len())
            {
                return Err(invalid(
                    "Добавьте вопрос и от 2 до 10 разных вариантов ответа.",
                ));
            }
        }
        if publishing {
            if trim(s(d, "body")).is_empty()
                && s(d, "title").is_empty()
                && array(d, "media").is_empty()
                && !present(d, "poll")
            {
                return Err(invalid("Добавьте текст или фото."));
            }
            if s(d, "kind") == "photoCarousel" && array(d, "media").is_empty() {
                return Err(invalid("Добавьте хотя бы одно вложение."));
            }
            if s(d, "kind") != "photoCarousel" && !array(d, "media").is_empty() {
                return Err(invalid("Для вложений выберите формат «Медиа»."));
            }
            if s(d, "kind") == "poll" && !present(d, "poll") {
                return Err(invalid("Добавьте опрос."));
            }
            if s(d, "kind") == "question" && trim(s(d, "title")).is_empty() {
                return Err(invalid("Сформулируйте вопрос в заголовке."));
            }
        }
        let mut prepared = d.clone();
        prepared["media"] = media;
        Ok(prepared)
    }
    fn check_draft_revision(&self, command: &Value, key: &str) -> Result<(), FeedError> {
        if let Some(expected) = command.get("expectedDraftRevision") {
            if expected.as_u64() != Some(*self.draft_revisions.get(key).unwrap_or(&0)) {
                return Err(FeedError::StaleDraft);
            }
        }
        Ok(())
    }
    fn advance_draft_revision(&mut self, key: &str) -> Result<(), FeedError> {
        let old = *self.draft_revisions.get(key).unwrap_or(&0);
        self.draft_revisions.insert(
            key.into(),
            old.checked_add(1).ok_or(FeedError::CounterExhausted)?,
        );
        Ok(())
    }
    pub(super) fn save_draft(&mut self, command: &Value) -> Result<(), FeedError> {
        let draft = &command["draft"];
        let id = string(draft, "id")?;
        // A delayed autosave after publication never reintroduces the sent draft.
        if let Some(post) = self.posts().iter().find(|p| s(p, "id") == id) {
            return if s(&post["author"], "id") == self.context.user_id {
                Ok(())
            } else {
                Err(FeedError::PermissionDenied)
            };
        }
        self.check_draft_revision(command, "post")?;
        let prepared = self.validate_draft(draft, false)?;
        let old = &self.document["snapshot"]["draft"];
        let merged = preserve_draft_extensions((s(old, "id") == id).then_some(old), &prepared);
        if old != &merged {
            self.document["snapshot"]["draft"] = merged;
            self.advance_draft_revision("post")?;
        }
        Ok(())
    }
    pub(super) fn publish(&mut self, command: &Value) -> Result<Value, FeedError> {
        let draft = &command["draft"];
        let id = string(draft, "id")?;
        if let Some(post) = self.posts().iter().find(|p| s(p, "id") == id) {
            if s(&post["author"], "id") != self.context.user_id {
                return Err(FeedError::PermissionDenied);
            }
            return Ok(self.project(post));
        }
        self.check_draft_revision(command, "post")?;
        let prepared = self.validate_draft(draft, true)?;
        if self.posts().len() >= 10_000 {
            return Err(invalid("Достигнут предел публикаций локального режима."));
        }
        let old = &self.document["snapshot"]["draft"];
        let mut post = preserve_draft_extensions((s(old, "id") == id).then_some(old), &prepared);
        post["title"] = json!(trim(s(draft, "title")));
        post["body"] = json!(trim(s(draft, "body")));
        let tag_values = deduplicate_tags(
            array(draft, "tags")
                .iter()
                .map(|t| trim(t.as_str().unwrap_or("")).to_owned()),
        );
        post["tags"] = json!(tag_values);
        post["author"] = self.author();
        post["createdAt"] = now(command)?;
        for k in ["editedAt", "deletedAt", "acceptedAnswerID"] {
            optional(&mut post, k, None);
        }
        for k in [
            "isLiked",
            "isSaved",
            "isFollowingAuthor",
            "isFollowingCommunity",
            "isCuratorPick",
            "isRemoved",
            "isIllustrative",
        ] {
            post[k] = json!(false);
        }
        post["likeCount"] = json!(0);
        post["comments"] = json!([]);
        post["reactions"] = json!([]);
        if s(old, "id") == id {
            let new_id = generated(command, "newDraftID")?;
            if new_id == id || self.posts().iter().any(|p| s(p, "id") == new_id) {
                return Err(FeedError::Conflict);
            }
            self.document["snapshot"]["draft"] =
                merge_dto(Some(old), &empty_draft(new_id), DRAFT_KEYS);
            self.advance_draft_revision("post")?;
        }
        array_mut(&mut self.document, "posts").push(post.clone());
        Ok(self.project(&post))
    }
    fn validate_comment(&self, d: &Value, submitting: bool) -> Result<Value, FeedError> {
        validate_comment_draft_shape(d)?;
        valid_uuid(s(d, "id"))?;
        let i = self.visible_index(s(d, "postID"))?;
        let p = &self.posts()[i];
        text(s(d, "body"), 2000, false)?;
        let media = self.owned_media(&d["media"], 4)?;
        if present(d, "sticker") && !array(d, "media").is_empty()
            || present(d, "voice") && (!array(d, "media").is_empty() || present(d, "sticker"))
        {
            return Err(invalid(
                "Добавьте до 4 фотографий, один стикер или голосовую запись.",
            ));
        }
        if array(d, "media").iter().any(|m| {
            !s(m, "relativePath").ends_with(".jpg") && !s(m, "relativePath").ends_with(".png")
        }) {
            return Err(FeedError::PermissionDenied);
        }
        let mut result = d.clone();
        result["media"] = media;
        if present(d, "voice") {
            let voice = &d["voice"];
            let duration = date(&voice["duration"])?;
            let m = &voice["media"];
            if duration <= 0.0
                || duration > 120.25
                || m["byteCount"].as_u64().is_none_or(|b| b > 4 * 1024 * 1024)
                || s(m, "relativePath") != format!("{}.m4a", s(m, "id"))
            {
                return Err(FeedError::PermissionDenied);
            }
            waveform(&voice["waveform"])?;
            let owned = self.owned_media(&json!([m]), 1)?;
            result["voice"]["media"] = owned[0].clone();
        }
        if let Some(reply) = opt_s(d, "replyToCommentID") {
            let c = &array(p, "comments")[find_id(array(p, "comments"), reply)?];
            if submitting && present(c, "deletedAt") {
                return Err(FeedError::NotFound);
            }
        }
        if submitting
            && trim(s(d, "body")).is_empty()
            && array(d, "media").is_empty()
            && !present(d, "sticker")
            && !present(d, "voice")
        {
            return Err(invalid(
                "Добавьте текст, фотографию, стикер или голосовую запись.",
            ));
        }
        Ok(result)
    }
    pub(super) fn save_comment_draft(&mut self, command: &Value) -> Result<(), FeedError> {
        let d = &command["draft"];
        let id = string(d, "id")?;
        let post_id = string(d, "postID")?;
        if let Some(sent) = self
            .posts()
            .iter()
            .flat_map(|p| array(p, "comments"))
            .find(|c| s(c, "id") == id)
        {
            return if s(sent, "postID") == post_id
                && s(&sent["author"], "id") == self.context.user_id
            {
                Ok(())
            } else {
                Err(FeedError::PermissionDenied)
            };
        }
        let key = format!("comment:{post_id}");
        self.check_draft_revision(command, &key)?;
        let prepared = self.validate_comment(d, false)?;
        let empty = trim(s(d, "body")).is_empty()
            && array(d, "media").is_empty()
            && !present(d, "sticker")
            && !present(d, "voice")
            && !present(d, "replyToCommentID");
        if !self.document["commentDrafts"].is_object() {
            self.document["commentDrafts"] = json!({});
        }
        let drafts = self.document["commentDrafts"]
            .as_object_mut()
            .expect("draft map initialized");
        let changed = if empty {
            drafts.remove(post_id).is_some()
        } else {
            if !drafts.contains_key(post_id) && drafts.len() >= 20 {
                return Err(invalid("Сохранено 20 черновиков комментариев."));
            }
            let old = drafts.get(post_id).filter(|old| s(old, "id") == id);
            let merged = preserve_comment_extensions(old, &prepared);
            let changed = drafts.get(post_id) != Some(&merged);
            drafts.insert(post_id.into(), merged);
            changed
        };
        if changed {
            self.advance_draft_revision(&key)?;
        }
        Ok(())
    }
    pub(super) fn submit_comment(&mut self, d: &Value, command: &Value) -> Result<(), FeedError> {
        validate_comment_draft_shape(d)?;
        let id = string(d, "id")?;
        let post_id = string(d, "postID")?;
        let pi = self.post_index(post_id)?;
        if let Some(sent) = self
            .posts()
            .iter()
            .flat_map(|p| array(p, "comments"))
            .find(|c| s(c, "id") == id)
        {
            let same_media = array(sent, "media").len() == array(d, "media").len()
                && array(sent, "media")
                    .iter()
                    .zip(array(d, "media"))
                    .all(|(a, b)| equivalent_media(a, b));
            let same_voice = if !present(sent, "voice") && !present(d, "voice") {
                true
            } else {
                present(sent, "voice")
                    && present(d, "voice")
                    && equivalent_media(&sent["voice"]["media"], &d["voice"]["media"])
                    && equivalent_wire_value(&sent["voice"]["duration"], &d["voice"]["duration"])
                    && equivalent_wire_value(&sent["voice"]["waveform"], &d["voice"]["waveform"])
            };
            if s(sent, "postID") != post_id
                || s(&sent["author"], "id") != self.context.user_id
                || s(sent, "body") != trim(s(d, "body"))
                || !same_media
                || opt_s(sent, "sticker") != opt_s(d, "sticker")
                || !same_voice
                || opt_s(&sent["reply"], "commentID") != opt_s(d, "replyToCommentID")
                || present(sent, "deletedAt")
            {
                return Err(FeedError::Conflict);
            }
            return Ok(());
        }
        let prepared = self.validate_comment(d, true)?;
        if array(&self.posts()[pi], "comments").len() >= 1000 {
            return Err(invalid("Достигнут предел комментариев локального режима."));
        }
        let stored = self.document["commentDrafts"]
            .get(post_id)
            .filter(|old| s(old, "id") == id);
        let mut comment = preserve_comment_extensions(stored, &prepared);
        optional(&mut comment, "replyToCommentID", None);
        comment["author"] = self.author();
        comment["body"] = json!(trim(s(d, "body")));
        comment["createdAt"] = now(command)?;
        comment["reactions"] = json!([]);
        for key in ["reply", "editedAt", "deletedAt"] {
            optional(&mut comment, key, None);
        }
        if let Some(reply_id) = opt_s(d, "replyToCommentID") {
            let source = &array(&self.posts()[pi], "comments")
                [find_id(array(&self.posts()[pi], "comments"), reply_id)?];
            // Foundation's old quote carries no source revision. Its absence is
            // preserved; a historical version is never fabricated on import.
            comment["reply"] = json!({"commentID":reply_id,"authorName":source["author"]["name"],"text":prefix(s(source,"body"),240)});
        }
        array_mut(&mut self.document["posts"][pi], "comments").push(comment);
        if self.document["commentDrafts"]
            .get(post_id)
            .is_some_and(|d| s(d, "id") == id)
        {
            self.document["commentDrafts"]
                .as_object_mut()
                .expect("stored draft map")
                .remove(post_id);
            self.advance_draft_revision(&format!("comment:{post_id}"))?;
        }
        Ok(())
    }
}
fn preserve_draft_extensions(old: Option<&Value>, new: &Value) -> Value {
    let mut result = merge_dto(old, new, DRAFT_KEYS);
    if let Some(old) = old {
        if present(new, "community") && s(&old["community"], "id") == s(&new["community"], "id") {
            result["community"] =
                merge_dto(Some(&old["community"]), &new["community"], &["id", "name"]);
        }
        if present(new, "poll") && s(&old["poll"], "id") == s(&new["poll"], "id") {
            result["poll"] = merge_dto(
                Some(&old["poll"]),
                &new["poll"],
                &["id", "question", "options", "selectedOptionID"],
            );
            for option in array_mut(&mut result["poll"], "options") {
                let prior = array(&old["poll"], "options")
                    .iter()
                    .find(|o| s(o, "id") == s(option, "id"));
                *option = merge_dto(prior, option, &["id", "text", "voteCount"]);
            }
        }
    }
    result
}
fn preserve_comment_extensions(old: Option<&Value>, new: &Value) -> Value {
    let mut result = merge_dto(old, new, COMMENT_DRAFT_KEYS);
    if let Some(old) = old {
        if present(new, "voice")
            && s(&old["voice"]["media"], "id") == s(&new["voice"]["media"], "id")
        {
            result["voice"] = merge_dto(
                Some(&old["voice"]),
                &new["voice"],
                &["media", "duration", "waveform"],
            );
        }
    }
    result
}
