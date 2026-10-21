use super::{DocumentState, FeedError, helpers::*};
use serde_json::{Value, json};
use std::collections::BTreeSet;

impl DocumentState {
    pub(super) fn project(&self, post: &Value) -> Value {
        let mut p = post.clone();
        let prefs = self.preferences();
        p["isFollowingAuthor"] = json!(contains(
            prefs,
            "followedAuthorIDs",
            s(&post["author"], "id")
        ));
        p["isFollowingCommunity"] = json!(
            present(post, "community")
                && contains(prefs, "followedCommunityIDs", s(&post["community"], "id"))
        );
        p
    }
    pub(super) fn projected_post(&self, id: &str) -> Result<Value, FeedError> {
        Ok(self.project(self.post_ref(id)?))
    }
    pub(super) fn page(&self, command: &Value) -> Result<Value, FeedError> {
        let query = canonical_query(&command["query"])?;
        let prefs = self.preferences();
        let interests = canonical_strings(array(prefs, "interests"))?;
        let rank = |post: &Value| {
            i64::from(
                s(&query, "mode") == "forYou" && interests.iter().any(|c| c == s(post, "category")),
            )
        };
        let cursor = if present(command, "cursor") {
            let encoded =
                string(&command["cursor"], "value").map_err(|_| FeedError::StaleCursor)?;
            if encoded.len() >= 16_384 {
                return Err(FeedError::StaleCursor);
            }
            unique_json(encoded.as_bytes()).map_err(|_| FeedError::StaleCursor)?;
            let c: Value = serde_json::from_str(encoded).map_err(|_| FeedError::StaleCursor)?;
            if s(&c, "format") != "nexus.feed.cursor"
                || c["version"] != json!(1)
                || s(&c, "accountID") != self.context.account_id
                || s(&c, "ownerID") != self.context.user_id
                || c["query"] != query
                || c["interests"] != json!(interests)
                || c["rank"].as_i64().is_none()
                || c["id"].as_str().is_none()
            {
                return Err(FeedError::StaleCursor);
            }
            date(&c["cutoff"]).map_err(|_| FeedError::StaleCursor)?;
            date(&c["date"]).map_err(|_| FeedError::StaleCursor)?;
            Some(c)
        } else {
            None
        };
        let cutoff = if let Some(c) = &cursor {
            c["cutoff"].clone()
        } else {
            now(command)?
        };
        let cutoff_num = date(&cutoff)?;
        let locale_matches = if present(command, "localeMatchPostIDs") {
            if command["matchRevision"].as_u64() != Some(self.revision) {
                return Err(FeedError::StaleCursor);
            }
            Some(
                canonical_strings(
                    command["localeMatchPostIDs"]
                        .as_array()
                        .ok_or(invalid("Некорректный результат поиска."))?,
                )?
                .into_iter()
                .collect::<BTreeSet<_>>(),
            )
        } else {
            None
        };
        let collection = opt_s(&query, "collectionID").and_then(|id| {
            array(&self.document["snapshot"], "collections")
                .iter()
                .find(|c| s(c, "id") == id)
        });
        let search = trim(s(&query, "search")).to_lowercase();
        let tag = opt_s(&query, "tag").map(str::to_lowercase);
        let mut posts = self
            .posts()
            .iter()
            .filter(|p| {
                let id = s(p, "id");
                let author = s(&p["author"], "id");
                !flag(p, "isRemoved")
                    && !contains(prefs, "blockedAuthorIDs", author)
                    && !contains(prefs, "hiddenPostIDs", id)
                    && !contains(prefs, "notInterestedPostIDs", id)
                    && (s(&query, "mode") != "subscriptions"
                        || contains(prefs, "followedAuthorIDs", author)
                        || present(p, "community")
                            && contains(prefs, "followedCommunityIDs", s(&p["community"], "id")))
                    && opt_s(&query, "category").is_none_or(|k| s(p, "category") == k)
                    && (!flag(&query, "savedOnly") || flag(p, "isSaved"))
                    && (!present(&query, "collectionID")
                        || collection.is_some_and(|c| contains(c, "postIDs", id)))
                    && (!flag(&query, "curatorPicksOnly") || flag(p, "isCuratorPick"))
                    && opt_s(&query, "authorID").is_none_or(|a| author == a)
                    && (if let Some(matches) = &locale_matches {
                        matches.contains(id)
                    } else {
                        tag.as_ref().is_none_or(|tag| {
                            array(p, "tags")
                                .iter()
                                .any(|t| t.as_str().is_some_and(|s| s.to_lowercase() == *tag))
                        }) && (search.is_empty()
                            || [s(p, "title"), s(p, "body"), s(&p["author"], "name")]
                                .into_iter()
                                .chain(array(p, "tags").iter().filter_map(Value::as_str))
                                .any(|x| x.to_lowercase().contains(&search)))
                    })
                    && date(&p["createdAt"]).is_ok_and(|d| d <= cutoff_num)
                    && cursor.as_ref().is_none_or(|c| {
                        let r = rank(p);
                        let cr = c["rank"].as_i64().unwrap_or(0);
                        let d = date(&p["createdAt"]).unwrap_or(0.0);
                        let cd = date(&c["date"]).unwrap_or(0.0);
                        r < cr || r == cr && (d < cd || d == cd && id < s(c, "id"))
                    })
            })
            .collect::<Vec<_>>();
        posts.sort_by(|a, b| {
            rank(b)
                .cmp(&rank(a))
                .then_with(|| {
                    date(&b["createdAt"])
                        .unwrap_or(0.0)
                        .total_cmp(&date(&a["createdAt"]).unwrap_or(0.0))
                })
                .then_with(|| s(b, "id").cmp(s(a, "id")))
        });
        let size = command["limit"].as_i64().unwrap_or(30).clamp(1, 100) as usize;
        let next = if posts.len() > size {
            let last = posts[size - 1];
            let cursor = json!({"format":"nexus.feed.cursor","version":1,"accountID":self.context.account_id,"ownerID":self.context.user_id,"query":query,"interests":interests,"cutoff":cutoff,"rank":rank(last),"date":last["createdAt"],"id":last["id"]});
            Some(json!({"value":serde_json::to_string(&cursor).map_err(json_error)?}))
        } else {
            None
        };
        Ok(
            json!({"items":posts.into_iter().take(size).map(|p|self.project(p)).collect::<Vec<_>>(),"nextCursor":next}),
        )
    }
}
fn canonical_query(input: &Value) -> Result<Value, FeedError> {
    object(input)?;
    let mode = opt_s(input, "mode").unwrap_or("forYou");
    enum_value(mode, &["forYou", "subscriptions"])?;
    let mut q = json!({"mode":mode,"search":opt_s(input,"search").unwrap_or(""),"savedOnly":flag(input,"savedOnly"),"curatorPicksOnly":flag(input,"curatorPicksOnly")});
    for k in ["category", "collectionID", "authorID", "tag"] {
        if present(input, k) {
            q[k] = json!(string(input, k)?);
        }
    }
    if let Some(c) = opt_s(&q, "category") {
        enum_value(c, CATEGORIES)?;
    }
    Ok(q)
}
