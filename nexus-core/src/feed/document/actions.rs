use super::{DocumentState, FeedError, helpers::*};
use serde_json::{Value, json};
use std::collections::BTreeSet;

impl DocumentState {
    pub(super) fn perform(&mut self, command: &Value) -> Result<(), FeedError> {
        let a = &command["action"];
        object(a)?;
        let kind = string(a, "kind")?;
        match kind {
            "set_like" | "set_reaction" => {
                let i = self.visible_index(string(a, "postID")?)?;
                let reaction = if kind == "set_like" {
                    if boolean(a, "value")? {
                        Some("heart")
                    } else {
                        let p = &self.posts()[i];
                        let selected = if present(p, "reactions") {
                            array(p, "reactions")
                                .iter()
                                .find(|r| flag(r, "isSelected"))
                                .map(|r| s(r, "kind"))
                        } else if flag(p, "isLiked") {
                            Some("heart")
                        } else {
                            None
                        };
                        if selected != Some("heart") {
                            if present(p, "reactions") {
                                let heart = array(p, "reactions")
                                    .iter()
                                    .find(|r| s(r, "kind") == "heart")
                                    .cloned();
                                let target = &mut self.document["posts"][i];
                                target["likeCount"] = heart
                                    .as_ref()
                                    .map(|r| r["count"].clone())
                                    .unwrap_or(json!(0));
                                target["isLiked"] =
                                    json!(heart.as_ref().is_some_and(|r| flag(r, "isSelected")));
                            }
                            return Ok(());
                        }
                        None
                    }
                } else {
                    opt_s(a, "reaction")
                };
                select_reaction(&mut self.document["posts"][i], reaction, true)?;
            }
            "set_comment_reaction" | "edit_comment" | "delete_own_comment" => {
                let id = string(a, "postID")?;
                let i = self.visible_index(id)?;
                let ci = find_id(array(&self.posts()[i], "comments"), string(a, "commentID")?)?;
                let old = self.posts()[i]["comments"][ci].clone();
                if kind != "delete_own_comment" && present(&old, "deletedAt") {
                    return Err(FeedError::NotFound);
                }
                if kind == "set_comment_reaction" {
                    select_reaction(
                        &mut self.document["posts"][i]["comments"][ci],
                        opt_s(a, "reaction"),
                        false,
                    )?;
                } else {
                    if s(&old["author"], "id") != self.context.user_id {
                        return Err(FeedError::PermissionDenied);
                    }
                    if kind == "edit_comment" {
                        let body = text(
                            string(a, "body")?,
                            2000,
                            array(&old, "media").is_empty()
                                && !present(&old, "voice")
                                && !present(&old, "sticker"),
                        )?;
                        let c = &mut self.document["posts"][i]["comments"][ci];
                        c["body"] = json!(body);
                        c["editedAt"] = now(command)?;
                    } else {
                        let when = if present(&old, "deletedAt") {
                            old["deletedAt"].clone()
                        } else {
                            now(command)?
                        };
                        let c = &mut self.document["posts"][i]["comments"][ci];
                        c["body"] = json!("");
                        c["media"] = json!([]);
                        c["reactions"] = json!([]);
                        c["deletedAt"] = when;
                        optional(c, "voice", None);
                        optional(c, "sticker", None);
                        if opt_s(&self.posts()[i], "acceptedAnswerID") == Some(s(&old, "id")) {
                            optional(&mut self.document["posts"][i], "acceptedAnswerID", None);
                        }
                    }
                }
            }
            "vote" => {
                let i = self.visible_index(string(a, "postID")?)?;
                let p = &mut self.document["posts"][i]["poll"];
                if !p.is_object() {
                    return Err(FeedError::NotFound);
                }
                let wanted = opt_s(a, "optionID");
                if let Some(id) = wanted {
                    find_id(array(p, "options"), id)?;
                }
                if opt_s(p, "selectedOptionID") != wanted {
                    let previous = opt_s(p, "selectedOptionID").map(str::to_owned);
                    for o in array_mut(p, "options") {
                        let id = s(o, "id").to_owned();
                        let n = o["voteCount"]
                            .as_i64()
                            .ok_or(invalid("Некорректное число голосов."))?;
                        if previous.as_deref() == Some(&id) {
                            o["voteCount"] = json!(n.saturating_sub(1).max(0));
                        }
                        if wanted == Some(&id) {
                            o["voteCount"] =
                                json!(n.checked_add(1).ok_or(FeedError::CounterExhausted)?);
                        }
                    }
                    optional(p, "selectedOptionID", wanted.map(|v| json!(v)));
                }
            }
            "remember_search" => {
                if present(command, "equalSearches")
                    && command["matchRevision"].as_u64() != Some(self.revision)
                {
                    return Err(FeedError::StaleCursor);
                }
                let query = text(string(a, "text")?, 200, false)?;
                if !query.is_empty() {
                    let history = array_mut(
                        &mut self.document["snapshot"]["preferences"],
                        "recentSearches",
                    );
                    let equal = command.get("equalSearches").and_then(Value::as_array);
                    history.retain(|v| {
                        if let Some(equal) = equal {
                            !equal.contains(v)
                        } else {
                            v.as_str()
                                .is_none_or(|s| s.to_lowercase() != query.to_lowercase())
                        }
                    });
                    history.insert(0, json!(query));
                    history.truncate(20);
                }
            }
            "clear_recent_searches" => {
                self.document["snapshot"]["preferences"]["recentSearches"] = json!([])
            }
            "set_mode_scroll_anchor" => {
                let mode = string(a, "mode")?;
                enum_value(mode, &["forYou", "subscriptions"])?;
                let id = opt_s(a, "postID");
                if let Some(id) = id {
                    if id != "feed-top" {
                        self.post_index(id)?;
                    }
                }
                let prefs = &mut self.document["snapshot"]["preferences"];
                if !prefs["modeScrollAnchors"].is_object() {
                    prefs["modeScrollAnchors"] = json!({});
                }
                optional(&mut prefs["modeScrollAnchors"], mode, id.map(|v| json!(v)));
            }
            "set_comment_scroll_anchor" => {
                let id = string(a, "postID")?;
                let p = self.post_ref(id)?;
                let cid = opt_s(a, "commentID");
                if let Some(cid) = cid {
                    find_id(array(p, "comments"), cid)?;
                }
                let prefs = &mut self.document["snapshot"]["preferences"];
                if !prefs["commentScrollAnchors"].is_object() {
                    prefs["commentScrollAnchors"] = json!({});
                }
                optional(
                    &mut prefs["commentScrollAnchors"],
                    id,
                    cid.map(|v| json!(v)),
                );
            }
            "set_saved" => {
                let id = string(a, "postID")?;
                let i = self.visible_index(id)?;
                let value = boolean(a, "value")?;
                self.document["posts"][i]["isSaved"] = json!(value);
                if !value {
                    for c in array_mut(&mut self.document["snapshot"], "collections") {
                        update_set(c, "postIDs", id, false);
                    }
                }
            }
            "set_following" | "set_blocked" => {
                let id = string(a, "authorID")?;
                if id == self.context.user_id
                    || !self.posts().iter().any(|p| s(&p["author"], "id") == id)
                {
                    return Err(invalid("Недоступное действие для этого автора."));
                }
                let value = boolean(a, "value")?;
                update_set(
                    &mut self.document["snapshot"]["preferences"],
                    if kind == "set_following" {
                        "followedAuthorIDs"
                    } else {
                        "blockedAuthorIDs"
                    },
                    id,
                    value,
                );
            }
            "set_following_community" => {
                let id = string(a, "communityID")?;
                if !self.posts().iter().any(|p| s(&p["community"], "id") == id) {
                    return Err(FeedError::NotFound);
                }
                let value = boolean(a, "value")?;
                update_set(
                    &mut self.document["snapshot"]["preferences"],
                    "followedCommunityIDs",
                    id,
                    value,
                );
            }
            "set_hidden" | "set_not_interested" => {
                let id = string(a, "postID")?;
                self.post_index(id)?;
                let value = boolean(a, "value")?;
                update_set(
                    &mut self.document["snapshot"]["preferences"],
                    if kind == "set_hidden" {
                        "hiddenPostIDs"
                    } else {
                        "notInterestedPostIDs"
                    },
                    id,
                    value,
                );
            }
            "set_interests" => {
                let values = a["values"]
                    .as_array()
                    .ok_or(invalid("Выберите интересы."))?;
                let values = canonical_strings(values)?;
                for c in &values {
                    enum_value(c, CATEGORIES)?;
                }
                self.document["snapshot"]["preferences"]["interests"] = json!(values);
            }
            "update_post" => {
                let id = string(a, "postID")?;
                let i = self.visible_index(id)?;
                let old = &self.posts()[i];
                if s(&old["author"], "id") != self.context.user_id {
                    return Err(FeedError::PermissionDenied);
                }
                let title = text(string(a, "title")?, 140, s(old, "kind") == "question")?;
                let body = text(string(a, "body")?, 8000, false)?;
                let media = if present(a, "media") {
                    self.owned_media(&a["media"], 6)?
                } else {
                    old["media"].clone()
                };
                if title.is_empty()
                    && body.is_empty()
                    && media.as_array().is_none_or(Vec::is_empty)
                    && !present(old, "poll")
                {
                    return Err(invalid("Добавьте текст или вложение."));
                }
                let tags = tags(&a["tags"])?;
                let p = &mut self.document["posts"][i];
                p["title"] = json!(title);
                p["body"] = json!(body);
                p["media"] = media;
                p["tags"] = tags;
                p["editedAt"] = now(command)?;
                self.audit(command, id, None, "post.edited", "")?;
            }
            "delete_own_post" => {
                let id = string(a, "postID")?;
                let i = self.post_index(id)?;
                let p = &self.posts()[i];
                if s(&p["author"], "id") != self.context.user_id {
                    return Err(FeedError::PermissionDenied);
                }
                if !present(p, "deletedAt") {
                    let p = &mut self.document["posts"][i];
                    p["isRemoved"] = json!(true);
                    p["deletedAt"] = now(command)?;
                    p["media"] = json!([]);
                    for c in array_mut(p, "comments") {
                        c["media"] = json!([]);
                        optional(c, "voice", None);
                    }
                    if let Some(d) = self.document["commentDrafts"].as_object_mut() {
                        d.remove(id);
                    }
                    self.audit(command, id, None, "post.deleted", "")?;
                }
            }
            "add_comment" => {
                let d = json!({"id":generated(command,"id")?,"postID":string(a,"postID")?,"body":string(a,"body")?,"media":[]});
                self.submit_comment(&d, command)?;
            }
            "submit_comment" => self.submit_comment(&a["draft"], command)?,
            "accept_answer" => {
                let id = string(a, "postID")?;
                let i = self.visible_index(id)?;
                let p = &self.posts()[i];
                if s(p, "kind") != "question"
                    || (s(&p["author"], "id") != self.context.user_id
                        && !self.permits(
                            "moderator",
                            opt_s(&p["community"], "id"),
                            opt_s(p, "category"),
                        ))
                {
                    return Err(FeedError::PermissionDenied);
                }
                let cid = opt_s(a, "commentID");
                if let Some(cid) = cid {
                    let c = &array(p, "comments")[find_id(array(p, "comments"), cid)?];
                    if present(c, "deletedAt") || s(c, "postID") != id {
                        return Err(FeedError::NotFound);
                    }
                }
                optional(
                    &mut self.document["posts"][i],
                    "acceptedAnswerID",
                    cid.map(|v| json!(v)),
                );
                self.audit(
                    command,
                    id,
                    None,
                    "answer.accepted",
                    cid.unwrap_or("Ответ не выбран"),
                )?;
            }
            "create_collection" => {
                let name = text(string(a, "name")?, 60, true)?;
                let id = generated(command, "id")?;
                let c = array_mut(&mut self.document["snapshot"], "collections");
                if c.len() >= 100 {
                    return Err(invalid("Не больше 100 подборок."));
                }
                if c.iter().any(|c| s(c, "id") == id) {
                    return Err(FeedError::Conflict);
                }
                c.push(json!({"id":id,"name":name,"postIDs":[]}));
            }
            "rename_collection" | "delete_collection" => {
                let id = string(a, "id")?;
                let i = find_id(array(&self.document["snapshot"], "collections"), id)?;
                if kind == "rename_collection" {
                    let name = text(string(a, "name")?, 60, true)?;
                    self.document["snapshot"]["collections"][i]["name"] = json!(name);
                } else {
                    array_mut(&mut self.document["snapshot"], "collections").remove(i);
                }
            }
            "set_collection_post" => {
                let id = string(a, "postID")?;
                let i = self.visible_index(id)?;
                let ci = find_id(
                    array(&self.document["snapshot"], "collections"),
                    string(a, "collectionID")?,
                )?;
                let included = boolean(a, "included")?;
                let c = &mut self.document["snapshot"]["collections"][ci];
                update_set(c, "postIDs", id, false);
                if included {
                    array_mut(c, "postIDs").push(json!(id));
                    self.document["posts"][i]["isSaved"] = json!(true);
                }
            }
            "set_curator_pick" => {
                let id = string(a, "postID")?;
                let i = self.visible_index(id)?;
                let p = &self.posts()[i];
                if !self.permits(
                    "curator",
                    opt_s(&p["community"], "id"),
                    opt_s(p, "category"),
                ) {
                    return Err(FeedError::PermissionDenied);
                }
                let value = boolean(a, "value")?;
                self.document["posts"][i]["isCuratorPick"] = json!(value);
                self.audit(
                    command,
                    id,
                    None,
                    if value {
                        "curator.added"
                    } else {
                        "curator.removed"
                    },
                    "",
                )?;
            }
            "report" | "resolve_report" | "appeal_report" => self.moderate(command)?,
            "grant_role" | "revoke_role" => self.access(command)?,
            _ => return Err(invalid("Неизвестное действие ленты.")),
        }
        Ok(())
    }

    fn moderate(&mut self, command: &Value) -> Result<(), FeedError> {
        let a = &command["action"];
        let kind = string(a, "kind")?;
        if kind == "report" {
            let post_id = string(a, "postID")?;
            self.visible_index(post_id)?;
            let reason = string(a, "reason")?;
            enum_value(
                reason,
                &["spam", "harassment", "unsafe", "misinformation", "other"],
            )?;
            let note = text(string(a, "note")?, 1000, false)?;
            if array(&self.document["snapshot"], "reports")
                .iter()
                .any(|r| {
                    s(r, "postID") == post_id
                        && s(r, "reporterID") == self.context.user_id
                        && ["open", "appealed"].contains(&s(r, "status"))
                })
            {
                return Err(invalid("Жалоба уже ожидает рассмотрения."));
            }
            let id = generated(command, "id")?;
            if array(&self.document["snapshot"], "reports")
                .iter()
                .any(|r| s(r, "id") == id)
            {
                return Err(FeedError::Conflict);
            }
            let report = json!({"id":id,"postID":post_id,"reporterID":self.context.user_id,"reason":reason,"note":note,"createdAt":now(command)?,"status":"open"});
            array_mut(&mut self.document["snapshot"], "reports").push(report);
            self.audit(
                command,
                post_id,
                Some(id),
                "report.created",
                &format!("{reason}: {note}"),
            )?;
            return Ok(());
        }
        let id = string(a, "id")?;
        let ri = find_id(array(&self.document["snapshot"], "reports"), id)?;
        let report = self.document["snapshot"]["reports"][ri].clone();
        let post_id = string(&report, "postID")?;
        let pi = self.post_index(post_id)?;
        let post = &self.posts()[pi];
        let note = text(string(a, "note")?, 1000, true)?;
        if kind == "appeal_report" {
            if s(&report, "reporterID") != self.context.user_id
                && s(&post["author"], "id") != self.context.user_id
            {
                return Err(FeedError::PermissionDenied);
            }
            if !["dismissed", "removed"].contains(&s(&report, "status"))
                || present(&report, "appealNote")
            {
                return Err(invalid("Это решение пока нельзя обжаловать."));
            }
            self.document["snapshot"]["reports"][ri]["appealNote"] = json!(note);
            self.document["snapshot"]["reports"][ri]["status"] = json!("appealed");
            self.audit(command, post_id, Some(id), "report.appealed", &note)?;
        } else {
            if !self.permits(
                "moderator",
                opt_s(&post["community"], "id"),
                opt_s(post, "category"),
            ) {
                return Err(FeedError::PermissionDenied);
            }
            if !["open", "appealed"].contains(&s(&report, "status")) {
                return Err(invalid("Жалоба уже рассмотрена."));
            }
            let decision = string(a, "decision")?;
            enum_value(decision, &["dismiss", "remove", "restore"])?;
            if decision == "restore"
                && (s(&report, "status") != "appealed" || present(post, "deletedAt"))
            {
                return Err(invalid("Восстановление недоступно."));
            }
            let status = match decision {
                "dismiss" => "dismissed",
                "remove" => "removed",
                _ => "restored",
            };
            self.document["snapshot"]["reports"][ri]["status"] = json!(status);
            self.document["snapshot"]["reports"][ri]["resolutionNote"] = json!(note);
            if decision != "dismiss" {
                self.document["posts"][pi]["isRemoved"] = json!(decision == "remove");
            }
            self.audit(
                command,
                post_id,
                Some(id),
                &format!("report.{decision}"),
                &note,
            )?;
        }
        Ok(())
    }
    fn access(&mut self, command: &Value) -> Result<(), FeedError> {
        let a = &command["action"];
        if s(a, "kind") == "revoke_role" {
            let id = string(a, "grantID")?;
            let i = find_id(array(&self.document["snapshot"], "roleGrants"), id)?;
            let g = self.document["snapshot"]["roleGrants"][i].clone();
            let r = &g["assignment"];
            if !self.permits(
                "administrator",
                opt_s(r, "communityID"),
                opt_s(r, "category"),
            ) {
                return Err(FeedError::PermissionDenied);
            }
            array_mut(&mut self.document["snapshot"], "roleGrants").remove(i);
            self.audit(
                command,
                "",
                None,
                "role.revoked",
                &format!("{}:{}", s(&g, "userID"), s(r, "role")),
            )?;
        } else {
            let role = string(a, "role")?;
            enum_value(role, ROLES)?;
            let community = opt_s(a, "communityID");
            let category = opt_s(a, "category");
            if let Some(c) = category {
                enum_value(c, CATEGORIES)?;
            }
            if !self.permits("administrator", community, category) {
                return Err(FeedError::PermissionDenied);
            }
            if role == "owner" && community.is_none() {
                return Err(invalid("Владелец назначается конкретному сообществу."));
            }
            let user = text(string(a, "userID")?, 128, true)?;
            if array(&self.document["snapshot"], "roleGrants")
                .iter()
                .any(|g| {
                    s(g, "userID") == user
                        && s(&g["assignment"], "role") == role
                        && opt_s(&g["assignment"], "communityID") == community
                        && opt_s(&g["assignment"], "category") == category
                })
            {
                return Ok(());
            }
            let id = generated(command, "id")?;
            if array(&self.document["snapshot"], "roleGrants")
                .iter()
                .any(|g| s(g, "id") == id)
            {
                return Err(FeedError::Conflict);
            }
            let mut assignment = json!({"role":role});
            optional(&mut assignment, "communityID", community.map(|x| json!(x)));
            optional(&mut assignment, "category", category.map(|x| json!(x)));
            array_mut(&mut self.document["snapshot"], "roleGrants")
                .push(json!({"id":id,"userID":user,"assignment":assignment}));
            self.audit(
                command,
                "",
                None,
                "role.granted",
                &format!(
                    "{user}:{role}:{}:{}",
                    community.unwrap_or("local"),
                    category.unwrap_or("all")
                ),
            )?;
        }
        Ok(())
    }

    pub(super) fn owned_media(&self, value: &Value, limit: usize) -> Result<Value, FeedError> {
        let media = value.as_array().ok_or(invalid("Некорректные вложения."))?;
        if media.len() > limit {
            return Err(invalid("Слишком много вложений."));
        }
        let mut ids = BTreeSet::new();
        let mut result = Vec::new();
        for m in media {
            media_descriptor(m)?;
            if !ids.insert(s(m, "id")) {
                return Err(invalid("Вложения не должны повторяться."));
            }
            let registered = array(&self.document, "media")
                .iter()
                .find(|owned| equivalent_media(owned, m))
                .ok_or(FeedError::PermissionDenied)?;
            result.push(registered.clone());
        }
        Ok(Value::Array(result))
    }
    pub(super) fn register_media(&mut self, command: &Value) -> Result<Value, FeedError> {
        let media = &command["media"];
        media_descriptor(media)?;
        let id = string(media, "id")?;
        if let Some(old) = array(&self.document, "media")
            .iter()
            .find(|m| s(m, "id") == id)
        {
            if equivalent_media(old, media) {
                return Ok(old.clone());
            }
            return Err(FeedError::Conflict);
        }
        let bytes = media["byteCount"].as_u64().unwrap_or(0);
        let path = s(media, "relativePath");
        let photo = path.ends_with(".jpg") || path.ends_with(".png");
        if bytes == 0
            || bytes
                > if photo {
                    12 * 1024 * 1024
                } else {
                    64 * 1024 * 1024
                }
        {
            return Err(invalid("Медиафайл превышает допустимый размер."));
        }
        let kind = opt_s(media, "kind").unwrap_or("photo");
        if photo {
            if kind != "photo"
                || !["width", "height"]
                    .iter()
                    .all(|k| media[*k].as_u64().is_some_and(|v| (1..=16384).contains(&v)))
            {
                return Err(invalid("Некорректный размер фотографии."));
            }
        } else {
            if !["video", "audio"].contains(&kind) {
                return Err(invalid("Некорректный тип медиа."));
            }
            let duration = date(&media["durationSeconds"])?;
            if duration <= 0.0 || duration > 600.0 {
                return Err(invalid("Добавьте запись длительностью до 10 минут."));
            }
            if kind == "video"
                && !["width", "height"]
                    .iter()
                    .all(|k| media[*k].as_u64().is_some_and(|v| (1..=8192).contains(&v)))
            {
                return Err(invalid("Некорректный размер видео."));
            }
        }
        let total = array(&self.document, "media")
            .iter()
            .try_fold(bytes, |sum, m| {
                sum.checked_add(m["byteCount"].as_u64().unwrap_or(0))
            })
            .ok_or(FeedError::CounterExhausted)?;
        if total > 256 * 1024 * 1024 {
            return Err(invalid("Локальное хранилище медиа ограничено 256 МБ."));
        }
        array_mut(&mut self.document, "media").push(media.clone());
        Ok(media.clone())
    }
    /// Physical files are retained by the storage layer. Removing an unreferenced
    /// catalogue entry is safe only after all durable entities have been checked.
    pub(super) fn discard_media(&mut self, id: &str) -> Result<(), FeedError> {
        fn uses(value: &Value, id: &str) -> bool {
            array(value, "media").iter().any(|m| s(m, "id") == id)
                || s(&value["voice"]["media"], "id") == id
        }
        let used = self
            .posts()
            .iter()
            .any(|p| uses(p, id) || array(p, "comments").iter().any(|c| uses(c, id)))
            || uses(&self.document["snapshot"]["draft"], id)
            || self.document["commentDrafts"]
                .as_object()
                .is_some_and(|d| d.values().any(|v| uses(v, id)));
        if !used {
            array_mut(&mut self.document, "media").retain(|m| s(m, "id") != id);
        }
        Ok(())
    }
}
