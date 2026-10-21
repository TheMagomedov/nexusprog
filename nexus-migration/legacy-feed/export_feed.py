#!/usr/bin/env python3
"""Lossless, read-only legacy Feed export. Never opens the Swift repository."""
from __future__ import annotations

import argparse
import decimal
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import stat
import sys
import uuid

FORMAT = "nexus.legacy-feed-export"
VERSION = 1
MAX_MANIFEST = 64 * 1024 * 1024
CHUNK = 1024 * 1024


class ExportError(Exception):
    pass


def require(condition, message):
    if not condition:
        raise ExportError(message)


def canonical(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "Duplicate JSON object key")
        result[key] = value
    return result


def decode(data):
    try:
        return json.loads(data.decode("utf-8"), object_pairs_hook=unique_object,
                          parse_float=decimal.Decimal,
                          parse_constant=lambda _: (_ for _ in ()).throw(ExportError("Non-finite JSON number")))
    except (ValueError, UnicodeError, RecursionError) as error:
        raise ExportError("Invalid UTF-8 JSON document") from error


def plain_path(value):
    path = Path(os.path.abspath(value))
    # Parent directories must be trusted and not concurrently replaced. Refuse
    # existing symlink components, including a symlink supplied as the root.
    for part in reversed((path, *path.parents)):
        if part.exists() or part.is_symlink():
            require(not stat.S_ISLNK(part.lstat().st_mode), "Symlink path component")
    return path


def identity(value):
    return (value.st_dev, value.st_ino, value.st_mode, value.st_nlink,
            value.st_size, value.st_mtime_ns, value.st_ctime_ns)


def read_file(path, *, limit=None, sink=None, keep=False):
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    fd = os.open(path, flags)
    with os.fdopen(fd, "rb") as handle:
        before = os.fstat(handle.fileno())
        require(stat.S_ISREG(before.st_mode) and before.st_nlink == 1,
                "File must be regular, private, and not hard-linked")
        require(limit is None or before.st_size <= limit, "Manifest exceeds 64 MiB")
        hasher = hashlib.sha256()
        chunks = []
        count = 0
        while block := handle.read(CHUNK):
            count += len(block)
            require(limit is None or count <= limit, "Manifest exceeds 64 MiB")
            hasher.update(block)
            if sink is not None:
                sink.write(block)
            if keep:
                chunks.append(block)
        after = os.fstat(handle.fileno())
        require(identity(before) == identity(after) == identity(path.lstat()),
                "Source changed while reading")
        require(count == before.st_size, "File size changed while reading")
        return {"size": count, "sha256": hasher.hexdigest()}, identity(before), b"".join(chunks)


def object_value(value, label):
    require(isinstance(value, dict), label + " must be an object")
    return value


def array(value, label):
    require(isinstance(value, list), label + " must be an array")
    return value


def string(value, label):
    require(isinstance(value, str) and bool(value), label + " must be a nonempty string")
    require(not any(0xD800 <= ord(c) <= 0xDFFF for c in value), "Unpaired Unicode surrogate")
    return value


def integer(value, label):
    require(type(value) is int and 0 <= value <= 9_223_372_036_854_775_807,
            label + " must be a nonnegative Swift integer")
    return value


def date(value):
    require(type(value) in (int, decimal.Decimal), "Date must be Swift numeric reference seconds")
    try:
        require(math.isfinite(float(value)), "Date is outside finite Double range")
    except OverflowError as error:
        raise ExportError("Date is outside finite Double range") from error


def media_descriptor(value):
    value = object_value(value, "Media")
    identifier = string(value.get("id"), "Media id")
    try:
        uuid.UUID(identifier)
    except ValueError as error:
        raise ExportError("Media id must be a UUID") from error
    relative = string(value.get("relativePath"), "Media path")
    require(relative in [identifier + "." + extension for extension in
                         ("jpg", "png", "m4a", "mp3", "wav", "mp4", "mov")],
            "Media path does not match its owned UUID")
    integer(value.get("byteCount"), "Media byteCount")
    integer(value.get("width"), "Media width")
    integer(value.get("height"), "Media height")
    require(value.get("kind", "photo") in ("photo", "video", "audio"), "Unknown media kind")
    return identifier


def validate_document(document, account_id, owner_id):
    document = object_value(document, "Document")
    require(type(document.get("schema")) is int and document["schema"] == 1, "Unsupported legacy schema")
    require(document.get("accountID") == account_id and document.get("ownerID") == owner_id,
            "Account or owner does not match explicit identity")
    string(account_id, "Account id")
    string(owner_id, "Owner id")
    require(len(account_id.encode("utf-8")) <= 128, "Legacy account id exceeds 128 bytes")
    posts = array(document.get("posts"), "Posts")
    snapshot = object_value(document.get("snapshot"), "Snapshot")
    preferences = object_value(snapshot.get("preferences"), "Preferences")
    owned = {}
    for item in array(document.get("media", []), "Owned media"):
        key = media_descriptor(item)
        require(key not in owned, "Duplicate owned media id")
        owned[key] = item
    referenced = set()
    post_ids, comment_ids = set(), {}

    def attachments(value):
        for item in array(value.get("media", []), "Attachments"):
            key = media_descriptor(item)
            require(key in owned and item == owned[key], "Media reference differs from account catalogue")
            referenced.add(key)
        voice = value.get("voice")
        if voice is not None:
            voice = object_value(voice, "Voice")
            item = object_value(voice.get("media"), "Voice media")
            key = media_descriptor(item)
            require(key in owned and item == owned[key], "Voice media differs from account catalogue")
            referenced.add(key)

    def reactions(value):
        entries = array(value.get("reactions", []), "Reactions")
        kinds, selected = set(), 0
        for entry in entries:
            entry = object_value(entry, "Reaction")
            kind = entry.get("kind")
            require(kind in ("heart", "thumbsUp", "fire", "laugh", "wow") and kind not in kinds,
                    "Unknown or duplicate reaction")
            kinds.add(kind)
            integer(entry.get("count"), "Reaction count")
            require(type(entry.get("isSelected")) is bool, "Invalid reaction selection")
            selected += int(entry["isSelected"])
        require(selected <= 1, "Multiple selected reactions")

    def content(value):
        require(value.get("kind") in ("text", "photoCarousel", "question", "poll"), "Unknown post kind")
        require(value.get("category") in ("technology", "design", "life", "questions"), "Unknown category")
        for field in ("title", "body"):
            require(isinstance(value.get(field), str), "Invalid content string")
        for tag in array(value.get("tags"), "Tags"):
            string(tag, "Tag")
        attachments(value)
        poll = value.get("poll")
        if poll is not None:
            poll = object_value(poll, "Poll")
            string(poll.get("id"), "Poll id")
            require(isinstance(poll.get("question"), str), "Invalid poll question")
            options = set()
            for option in array(poll.get("options"), "Poll options"):
                option = object_value(option, "Option")
                key = string(option.get("id"), "Option id")
                require(key not in options, "Duplicate poll option")
                options.add(key)
                require(isinstance(option.get("text"), str), "Invalid option text")
                integer(option.get("voteCount"), "Vote count")
            require(poll.get("selectedOptionID") is None or poll["selectedOptionID"] in options,
                    "Selected poll option does not exist")

    for post in posts:
        post = object_value(post, "Post")
        key = string(post.get("id"), "Post id")
        require(key not in post_ids, "Duplicate post id")
        post_ids.add(key)
        author = object_value(post.get("author"), "Author")
        string(author.get("id"), "Author id")
        string(author.get("name"), "Author name")
        content(post)
        date(post.get("createdAt"))
        for field in ("editedAt", "deletedAt"):
            if post.get(field) is not None:
                date(post[field])
        integer(post.get("likeCount"), "Like count")
        for field in ("isLiked", "isSaved", "isFollowingAuthor", "isCuratorPick", "isRemoved", "isIllustrative"):
            require(type(post.get(field)) is bool, "Invalid post flag")
        reactions(post)
        comments = array(post.get("comments"), "Comments")
        ids = set()
        for comment in comments:
            comment = object_value(comment, "Comment")
            cid = string(comment.get("id"), "Comment id")
            require(cid not in ids and comment.get("postID") == key, "Invalid comment identity")
            ids.add(cid)
            object_value(comment.get("author"), "Comment author")
            string(comment["author"].get("id"), "Comment author id")
            string(comment["author"].get("name"), "Comment author name")
            require(isinstance(comment.get("body"), str), "Invalid comment body")
            date(comment.get("createdAt"))
            for field in ("editedAt", "deletedAt"):
                if comment.get(field) is not None:
                    date(comment[field])
            attachments(comment)
            reactions(comment)
        comment_ids[key] = ids
        require(post.get("acceptedAnswerID") is None or post["acceptedAnswerID"] in ids,
                "Accepted answer reference is missing")
        for comment in comments:
            if comment.get("reply") is not None:
                reply = object_value(comment["reply"], "Reply")
                require(reply.get("commentID") in ids, "Reply source reference is missing")
                require(isinstance(reply.get("authorName"), str) and isinstance(reply.get("text"), str),
                        "Invalid immutable quote")
    draft = object_value(snapshot.get("draft"), "Post draft")
    string(draft.get("id"), "Draft id")
    content(draft)
    drafts_value = document.get("commentDrafts")
    drafts = object_value({} if drafts_value is None else drafts_value, "Comment drafts")
    for key, draft in drafts.items():
        draft = object_value(draft, "Comment draft")
        require(key in post_ids and draft.get("postID") == key, "Comment draft post is missing")
        string(draft.get("id"), "Comment draft id")
        require(isinstance(draft.get("body"), str), "Invalid comment draft body")
        attachments(draft)
        require(draft.get("replyToCommentID") is None or draft["replyToCommentID"] in comment_ids[key],
                "Draft reply source is missing")
    collection_ids = set()
    for collection in array(snapshot.get("collections"), "Collections"):
        collection = object_value(collection, "Collection")
        key = string(collection.get("id"), "Collection id")
        require(key not in collection_ids, "Duplicate collection id")
        collection_ids.add(key)
        string(collection.get("name"), "Collection name")
        ids = array(collection.get("postIDs"), "Collection references")
        require(len(set(ids)) == len(ids) and all(p in post_ids for p in ids), "Invalid collection references")
    for field in ("hiddenPostIDs", "notInterestedPostIDs"):
        require(all(p in post_ids for p in array(preferences.get(field, []), field)), "Preference post is missing")
    for mode, key in object_value(preferences.get("modeScrollAnchors", {}), "Mode anchors").items():
        require(mode in ("forYou", "subscriptions") and (key == "feed-top" or key in post_ids), "Invalid mode anchor")
    for key, cid in object_value(preferences.get("commentScrollAnchors", {}), "Comment anchors").items():
        require(key in post_ids and cid in comment_ids[key], "Invalid comment anchor")
    report_ids = set()
    for report in array(snapshot.get("reports"), "Reports"):
        report = object_value(report, "Report")
        key = string(report.get("id"), "Report id")
        require(key not in report_ids and report.get("postID") in post_ids, "Invalid report reference")
        report_ids.add(key)
        string(report.get("reporterID"), "Reporter id")
        require(report.get("reason") in ("spam", "harassment", "unsafe", "misinformation", "other"), "Invalid report reason")
        require(report.get("status") in ("open", "dismissed", "removed", "appealed", "restored"), "Invalid report status")
        require(isinstance(report.get("note"), str), "Invalid report note")
        date(report.get("createdAt"))
    audit_ids = set()
    for entry in array(snapshot.get("audit"), "Audit"):
        entry = object_value(entry, "Audit entry")
        key = string(entry.get("id"), "Audit id")
        require(key not in audit_ids and entry.get("postID") in post_ids, "Invalid audit reference")
        audit_ids.add(key)
        require(entry.get("reportID") is None or entry["reportID"] in report_ids, "Missing audit report")
        string(entry.get("actorID"), "Audit actor")
        string(entry.get("action"), "Audit action")
        require(isinstance(entry.get("note"), str), "Invalid audit note")
        date(entry.get("createdAt"))
    grant_ids = set()
    for grant in array(snapshot.get("roleGrants"), "Role grants"):
        grant = object_value(grant, "Grant")
        key = string(grant.get("id"), "Grant id")
        require(key not in grant_ids, "Duplicate grant id")
        grant_ids.add(key)
        string(grant.get("userID"), "Grant user")
        assignment = object_value(grant.get("assignment"), "Grant assignment")
        require(assignment.get("role") in ("editor", "owner", "curator", "moderator", "administrator"), "Invalid grant role")
        require(assignment.get("category") in (None, "technology", "design", "life", "questions"), "Invalid grant category")
        if assignment.get("communityID") is not None:
            string(assignment["communityID"], "Grant community")
    return {"posts": len(posts), "comments": sum(map(len, comment_ids.values())),
            "commentDrafts": len(drafts), "ownedMedia": len(owned), "referencedMedia": len(referenced),
            "collections": len(collection_ids)}, owned


def scan(source, account_id, owner_id):
    source = plain_path(source)
    require(source.is_dir(), "Source account directory is missing")
    source_identity = identity(source.stat())
    require({p.name for p in source.iterdir()} <= {"feed-v1.json", "media"}, "Unexpected account directory entry")
    manifest_info, manifest_identity, raw = read_file(source / "feed-v1.json", limit=MAX_MANIFEST, keep=True)
    counts, owned = validate_document(decode(raw), account_id, owner_id)
    files = [{"path": "feed-v1.json", "role": "legacy-manifest", **manifest_info}]
    identities = {"feed-v1.json": manifest_identity}
    media_root = plain_path(source / "media")
    require(media_root.is_dir(), "Media directory is missing")
    media_identity = identity(media_root.stat())
    owned_paths = {item["relativePath"]: item for item in owned.values()}
    require(len(owned_paths) == len(owned), "Duplicate owned media path")
    found = set()
    for entry in sorted(media_root.iterdir()):
        # All orphan files are retained too; no cold-load garbage collection.
        require(entry.name not in (".", "..") and "\\" not in entry.name, "Invalid media filename")
        info, inode, _ = read_file(entry)
        item = owned_paths.get(entry.name)
        if item is not None:
            require(info["size"] == item["byteCount"], "Owned media byteCount differs from file")
            found.add(entry.name)
        relative = "media/" + entry.name
        files.append({"path": relative, "role": "owned-media" if item else "orphan-media", **info})
        identities[relative] = inode
    require(found == set(owned_paths), "Owned media file is missing")
    require(identity(source.stat()) == source_identity and identity(media_root.stat()) == media_identity,
            "Source directory changed during scan")
    require(read_file(source / "feed-v1.json", limit=MAX_MANIFEST)[0] == manifest_info,
            "Manifest changed during scan")
    counts["orphanFiles"] = sum(f["role"] == "orphan-media" for f in files)
    core = {"format": FORMAT, "version": VERSION, "legacySchema": 1,
            "accountID": account_id, "ownerID": owner_id, "files": files, "counts": counts}
    return {**core, "snapshotID": digest(canonical(core)), "domainImportReady": False}, identities


def sync_directory(path):
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def write_new(path, data):
    with path.open("xb") as handle:
        os.chmod(path, 0o600)
        handle.write(data)
        handle.flush()
        os.fsync(handle.fileno())


def verify(destination):
    destination = plain_path(destination)
    _, _, data = read_file(destination / "export.json", limit=MAX_MANIFEST, keep=True)
    receipt = decode(data)
    require(isinstance(receipt, dict) and receipt.get("format") == FORMAT and receipt.get("version") == VERSION,
            "Unsupported export receipt")
    expected = {"feed-v1.json", "media", "export.json"}
    require({p.name for p in destination.iterdir()} == expected, "Unexpected package entries")
    # Recreate receipt from contents, including all references and exact bytes.
    # scan expects only legacy entries; validate below without altering package.
    _, _, raw = read_file(destination / "feed-v1.json", limit=MAX_MANIFEST, keep=True)
    counts, owned = validate_document(decode(raw), receipt["accountID"], receipt["ownerID"])
    media_root = plain_path(destination / "media")
    require(media_root.is_dir(), "Package media directory is missing")
    declared = array(receipt.get("files"), "Export files")
    seen = set()
    for entry in declared:
        path = entry.get("path")
        require(isinstance(path, str) and (path == "feed-v1.json" or
                path.startswith("media/") and len(Path(path).parts) == 2 and
                Path(path).parts[1] not in (".", "..") and "\\" not in path),
                "Invalid package path")
        require(path not in seen, "Duplicate package path")
        seen.add(path)
        info, _, _ = read_file(plain_path(destination / path), limit=MAX_MANIFEST if path == "feed-v1.json" else None)
        require(info["size"] == entry.get("size") and info["sha256"] == entry.get("sha256"), "Package checksum mismatch")
        if path == "feed-v1.json":
            role = "legacy-manifest"
        else:
            matching = next((item for item in owned.values() if "media/" + item["relativePath"] == path), None)
            role = "owned-media" if matching else "orphan-media"
            if matching:
                require(matching["byteCount"] == info["size"], "Owned media byteCount mismatch")
        require(entry.get("role") == role, "Package role mismatch")
    actual = {"feed-v1.json"} | {"media/" + p.name for p in media_root.iterdir()}
    require(seen == actual, "Package file inventory mismatch")
    require(all("media/" + item["relativePath"] in seen for item in owned.values()), "Owned media is missing")
    counts["orphanFiles"] = sum(f["role"] == "orphan-media" for f in declared)
    core = {"format": FORMAT, "version": VERSION, "legacySchema": 1,
            "accountID": receipt["accountID"], "ownerID": receipt["ownerID"],
            "files": sorted(declared, key=lambda f: f["path"]), "counts": counts}
    require(receipt == {**core, "snapshotID": digest(canonical(core)), "domainImportReady": False},
            "Export receipt is inconsistent")
    return receipt


def export(source, destination, account_id, owner_id, *, source_quiescent=False, after_copy=None):
    require(source_quiescent, "Stop the legacy writer and explicitly confirm --source-quiescent")
    source, destination = plain_path(source), plain_path(destination)
    require(source != destination and source not in destination.parents and destination not in source.parents,
            "Destination must be separate from source")
    require(destination.parent.is_dir(), "Destination parent must already exist")
    lock_path = destination.with_name("." + destination.name + ".export.lock")
    lock_fd = os.open(lock_path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    with os.fdopen(lock_fd, "rb") as lock:
        require(stat.S_ISREG(os.fstat(lock.fileno()).st_mode) and os.fstat(lock.fileno()).st_nlink == 1,
                "Invalid export lock")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ExportError("Another exporter owns destination") from error
        receipt, identities = scan(source, account_id, owner_id)
        if destination.exists():
            require(verify(destination) == receipt, "Destination contains a different snapshot")
            return receipt
        partial = plain_path(destination.with_name("." + destination.name + ".partial"))
        marker = {"format": FORMAT + ".partial", "snapshotID": receipt["snapshotID"]}
        if not partial.exists():
            partial.mkdir(mode=0o700)
            write_new(partial / "owner.json", canonical(marker))
            (partial / "media").mkdir(mode=0o700)
            sync_directory(partial)
        else:
            if not (partial / "owner.json").exists():
                # Resume a crash after marker removal and before directory rename.
                require(verify(partial) == receipt, "Completed partial snapshot differs")
                os.rename(partial, destination)
                sync_directory(destination.parent)
                return receipt
            _, _, data = read_file(partial / "owner.json", keep=True, limit=MAX_MANIFEST)
            require(decode(data) == marker, "Partial export belongs to a different snapshot")
        allowed = {"owner.json", "media", "feed-v1.json", "export.json", ".copy"}
        require({p.name for p in partial.iterdir()} <= allowed, "Unexpected partial export entries")
        for entry in receipt["files"]:
            target = plain_path(partial / entry["path"])
            expected = {"size": entry["size"], "sha256": entry["sha256"]}
            if target.exists():
                require(read_file(target)[0] == expected, "Partial export checksum mismatch")
                continue
            # Incomplete copy is retained as a diagnostic; resume can safely
            # restart only the exporter-owned .copy file for this exact snapshot.
            temporary = plain_path(partial / ".copy")
            if temporary.exists():
                read_file(temporary)  # refuse symlinks/hardlinks/non-regular files
            with temporary.open("wb") as output:
                os.chmod(temporary, 0o600)
                info, inode, _ = read_file(source / entry["path"], sink=output)
                output.flush()
                os.fsync(output.fileno())
            require(info == expected and inode == identities[entry["path"]], "Source changed during export")
            os.replace(temporary, target)
            sync_directory(target.parent)
            if after_copy:
                after_copy(entry["path"])
        require(not (partial / ".copy").exists(), "Unexpected unfinished copy")
        final_receipt, final_identities = scan(source, account_id, owner_id)
        require(final_receipt == receipt and final_identities == identities, "Source changed before completion")
        output_receipt = partial / "export.json"
        if output_receipt.exists():
            require(read_file(output_receipt, keep=True)[2] == canonical(receipt), "Partial receipt mismatch")
        else:
            write_new(output_receipt, canonical(receipt))
        # Owner marker remains outside the committed package; deleting only our
        # own marker occurs after all payloads and receipt have been validated.
        (partial / "owner.json").unlink()
        verify(partial)
        sync_directory(partial)
        os.rename(partial, destination)
        sync_directory(destination.parent)
        return receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("preflight", "export"):
        command = commands.add_parser(name)
        command.add_argument("source", type=Path)
        if name == "export":
            command.add_argument("destination", type=Path)
        command.add_argument("--account-id", required=True)
        command.add_argument("--owner-id", required=True)
        command.add_argument("--source-quiescent", action="store_true", required=True)
    command = commands.add_parser("verify")
    command.add_argument("destination", type=Path)
    arguments = parser.parse_args()
    try:
        if arguments.command == "verify":
            receipt = verify(arguments.destination)
        elif arguments.command == "preflight":
            receipt = scan(arguments.source, arguments.account_id, arguments.owner_id)[0]
        else:
            receipt = export(arguments.source, arguments.destination, arguments.account_id,
                             arguments.owner_id, source_quiescent=arguments.source_quiescent)
        print(json.dumps({"status": {"export": "EXPORTED", "verify": "VERIFIED", "preflight": "PREFLIGHT_VALIDATED"}[arguments.command],
                          "snapshotID": receipt["snapshotID"], "counts": receipt["counts"],
                          "domainImportReady": False}, sort_keys=True))
    except (ExportError, OSError, KeyError, TypeError) as error:
        print("Export refused: " + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
