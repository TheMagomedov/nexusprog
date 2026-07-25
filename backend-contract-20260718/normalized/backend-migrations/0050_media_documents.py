"""Add canonical Telegram-like media documents and library revisions.

Revision ID: 0050_media_documents
Revises: 0049_expand_nexus_essentials
Create Date: 2026-07-17

The migration reconciles databases whose baseline tables pre-date Alembic.
Static first-party assets are backfilled only when the packaged file exists;
an absent optional asset never blocks schema deployment.
"""

from __future__ import annotations

import hashlib
import json
import mimetypes
from pathlib import Path
from uuid import uuid4

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql


revision = "0050_media_documents"
down_revision = "0049_expand_nexus_essentials"
branch_labels = None
depends_on = None

_EMPTY_HASH = "0" * 64
_NEXUS_PACK_ID = "7f4a8e10-6d65-4b31-9a80-000000000001"


def _inspector() -> sa.Inspector:
    return sa.inspect(op.get_bind())


def _has_table(table_name: str) -> bool:
    return _inspector().has_table(table_name)


def _columns(table_name: str) -> dict[str, dict]:
    return {column["name"]: column for column in _inspector().get_columns(table_name)}


def _constraint_names(table_name: str) -> set[str]:
    inspector = _inspector()
    names: set[str] = set()
    for getter in (
        inspector.get_check_constraints,
        inspector.get_foreign_keys,
        inspector.get_unique_constraints,
    ):
        for constraint in getter(table_name):
            if constraint.get("name"):
                names.add(constraint["name"])
    return names


def _add_column_if_missing(table_name: str, column: sa.Column) -> None:
    if column.name not in _columns(table_name):
        op.add_column(table_name, column)


def _ensure_check(table_name: str, name: str, condition: str) -> None:
    if name not in _constraint_names(table_name):
        op.create_check_constraint(name, table_name, condition)


def _ensure_fk(
    table_name: str,
    name: str,
    local_columns: list[str],
    remote_table: str,
    remote_columns: list[str],
    *,
    ondelete: str,
) -> None:
    for current in _inspector().get_foreign_keys(table_name):
        if (
            list(current.get("constrained_columns") or []) == local_columns
            and current.get("referred_table") == remote_table
        ):
            return
    op.create_foreign_key(
        name,
        table_name,
        remote_table,
        local_columns,
        remote_columns,
        ondelete=ondelete,
    )


def _ensure_index(
    table_name: str,
    name: str,
    columns: list[str],
    *,
    unique: bool = False,
    postgresql_where: sa.TextClause | None = None,
) -> None:
    indexes = {item["name"]: item for item in _inspector().get_indexes(table_name)}
    if name not in indexes:
        op.create_index(
            name,
            table_name,
            columns,
            unique=unique,
            postgresql_where=postgresql_where,
        )


def _create_media_tables() -> None:
    if not _has_table("media_blobs"):
        op.create_table(
            "media_blobs",
            sa.Column("id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("sha256", sa.String(64), nullable=False),
            sa.Column("storage_key", sa.Text(), nullable=False),
            sa.Column("mime_type", sa.String(100), nullable=False),
            sa.Column("byte_size", sa.BigInteger(), nullable=False),
            sa.Column(
                "created_at",
                sa.DateTime(timezone=True),
                server_default=sa.text("now()"),
                nullable=False,
            ),
            sa.CheckConstraint("byte_size > 0", name="ck_media_blobs_byte_size"),
            sa.CheckConstraint(
                "sha256 ~ '^[0-9a-f]{64}$'", name="ck_media_blobs_sha256"
            ),
            sa.PrimaryKeyConstraint("id"),
            sa.UniqueConstraint("sha256", name="uq_media_blobs_sha256"),
            sa.UniqueConstraint("storage_key", name="uq_media_blobs_storage_key"),
        )

    if not _has_table("media_documents"):
        op.create_table(
            "media_documents",
            sa.Column("id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("kind", sa.String(24), nullable=False),
            sa.Column("primary_blob_id", postgresql.UUID(as_uuid=True), nullable=True),
            sa.Column("created_by", postgresql.UUID(as_uuid=True), nullable=True),
            sa.Column("width", sa.Integer(), nullable=True),
            sa.Column("height", sa.Integer(), nullable=True),
            sa.Column("duration_ms", sa.Integer(), nullable=True),
            sa.Column("codec", sa.String(32), nullable=True),
            sa.Column(
                "has_audio",
                sa.Boolean(),
                server_default=sa.text("false"),
                nullable=False,
            ),
            sa.Column("status", sa.String(16), server_default="ready", nullable=False),
            sa.Column("revision", sa.BigInteger(), server_default="1", nullable=False),
            sa.Column(
                "attributes",
                postgresql.JSONB(astext_type=sa.Text()),
                server_default=sa.text("'{}'::jsonb"),
                nullable=False,
            ),
            sa.Column(
                "created_at",
                sa.DateTime(timezone=True),
                server_default=sa.text("now()"),
                nullable=False,
            ),
            sa.Column(
                "updated_at",
                sa.DateTime(timezone=True),
                server_default=sa.text("now()"),
                nullable=False,
            ),
            sa.CheckConstraint(
                "kind IN ('image', 'video', 'audio', 'animation', 'sticker', 'file')",
                name="ck_media_documents_kind",
            ),
            sa.CheckConstraint(
                "status IN ('processing', 'ready', 'rejected', 'deleted')",
                name="ck_media_documents_status",
            ),
            sa.CheckConstraint("revision > 0", name="ck_media_documents_revision"),
            sa.CheckConstraint(
                "(width IS NULL OR width > 0) AND (height IS NULL OR height > 0) "
                "AND (duration_ms IS NULL OR duration_ms >= 0)",
                name="ck_media_documents_dimensions",
            ),
            sa.ForeignKeyConstraint(
                ["primary_blob_id"], ["media_blobs.id"], ondelete="RESTRICT"
            ),
            sa.ForeignKeyConstraint(["created_by"], ["users.id"], ondelete="SET NULL"),
            sa.PrimaryKeyConstraint("id"),
            sa.UniqueConstraint(
                "kind",
                "primary_blob_id",
                name="uq_media_documents_kind_primary_blob",
            ),
        )
    _ensure_index(
        "media_documents",
        "idx_media_documents_creator",
        ["created_by", "created_at"],
    )
    _ensure_index(
        "media_documents", "idx_media_documents_status", ["status", "created_at"]
    )

    if not _has_table("media_document_variants"):
        op.create_table(
            "media_document_variants",
            sa.Column("document_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("role", sa.String(24), nullable=False),
            sa.Column("blob_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("width", sa.Integer(), nullable=True),
            sa.Column("height", sa.Integer(), nullable=True),
            sa.Column("duration_ms", sa.Integer(), nullable=True),
            sa.CheckConstraint(
                "role IN ('source', 'playback', 'poster', 'thumbnail', 'preview')",
                name="ck_media_document_variants_role",
            ),
            sa.CheckConstraint(
                "(width IS NULL OR width > 0) AND (height IS NULL OR height > 0) "
                "AND (duration_ms IS NULL OR duration_ms >= 0)",
                name="ck_media_document_variants_dimensions",
            ),
            sa.ForeignKeyConstraint(
                ["document_id"], ["media_documents.id"], ondelete="CASCADE"
            ),
            sa.ForeignKeyConstraint(["blob_id"], ["media_blobs.id"], ondelete="RESTRICT"),
            sa.PrimaryKeyConstraint("document_id", "role"),
        )
    _ensure_index(
        "media_document_variants",
        "idx_media_document_variants_blob",
        ["blob_id"],
    )

    if not _has_table("message_media"):
        op.create_table(
            "message_media",
            sa.Column("message_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("position", sa.Integer(), nullable=False),
            sa.Column("document_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("kind", sa.String(24), nullable=False),
            sa.Column("sticker_id", postgresql.UUID(as_uuid=True), nullable=True),
            sa.Column(
                "metadata",
                postgresql.JSONB(astext_type=sa.Text()),
                server_default=sa.text("'{}'::jsonb"),
                nullable=False,
            ),
            sa.CheckConstraint("position >= 0", name="ck_message_media_position"),
            sa.ForeignKeyConstraint(
                ["message_id"], ["messages.id"], ondelete="CASCADE"
            ),
            sa.ForeignKeyConstraint(
                ["document_id"], ["media_documents.id"], ondelete="RESTRICT"
            ),
            sa.ForeignKeyConstraint(["sticker_id"], ["stickers.id"], ondelete="SET NULL"),
            sa.PrimaryKeyConstraint("message_id", "position"),
        )
    _ensure_index(
        "message_media",
        "idx_message_media_document",
        ["document_id", "message_id"],
    )
    _ensure_index("message_media", "idx_message_media_sticker", ["sticker_id"])

    if not _has_table("user_media_revisions"):
        op.create_table(
            "user_media_revisions",
            sa.Column("user_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column(
                "stickers_revision", sa.BigInteger(), server_default="0", nullable=False
            ),
            sa.Column("gifs_revision", sa.BigInteger(), server_default="0", nullable=False),
            sa.Column(
                "updated_at",
                sa.DateTime(timezone=True),
                server_default=sa.text("now()"),
                nullable=False,
            ),
            sa.CheckConstraint(
                "stickers_revision >= 0 AND gifs_revision >= 0",
                name="ck_user_media_revisions_nonnegative",
            ),
            sa.ForeignKeyConstraint(["user_id"], ["users.id"], ondelete="CASCADE"),
            sa.PrimaryKeyConstraint("user_id"),
        )


def _extend_existing_tables() -> None:
    _add_column_if_missing(
        "sticker_packs", sa.Column("short_name", sa.String(64), nullable=True)
    )
    _add_column_if_missing(
        "sticker_packs",
        sa.Column("revision", sa.BigInteger(), server_default="1", nullable=False),
    )
    _add_column_if_missing(
        "sticker_packs",
        sa.Column(
            "content_hash", sa.String(64), server_default=_EMPTY_HASH, nullable=False
        ),
    )
    op.execute("UPDATE sticker_packs SET revision = 1 WHERE revision IS NULL OR revision < 1")
    op.execute(
        f"UPDATE sticker_packs SET content_hash = '{_EMPTY_HASH}' "
        "WHERE content_hash IS NULL OR content_hash !~ '^[0-9a-f]{64}$'"
    )
    op.execute(
        "UPDATE sticker_packs SET short_name = 'nexus_essentials' "
        f"WHERE id = '{_NEXUS_PACK_ID}'::uuid AND short_name IS NULL"
    )
    _ensure_index(
        "sticker_packs",
        "uq_sticker_packs_short_name",
        ["short_name"],
        unique=True,
        postgresql_where=sa.text("short_name IS NOT NULL"),
    )
    _ensure_check("sticker_packs", "ck_sticker_packs_revision", "revision > 0")
    _ensure_check(
        "sticker_packs",
        "ck_sticker_packs_content_hash",
        "content_hash ~ '^[0-9a-f]{64}$'",
    )

    _add_column_if_missing(
        "stickers",
        sa.Column("document_id", postgresql.UUID(as_uuid=True), nullable=True),
    )
    _add_column_if_missing(
        "stickers",
        sa.Column("format", sa.String(16), server_default="static", nullable=False),
    )
    op.execute(
        "UPDATE stickers SET format = CASE "
        "WHEN mime_type = 'application/x-tgsticker' THEN 'tgs' "
        "WHEN mime_type = 'video/webm' THEN 'video' ELSE 'static' END"
    )
    _ensure_fk(
        "stickers",
        "fk_stickers_document_id_media_documents",
        ["document_id"],
        "media_documents",
        ["id"],
        ondelete="SET NULL",
    )
    _ensure_check(
        "stickers", "ck_stickers_format", "format IN ('static', 'tgs', 'video')"
    )
    _ensure_index("stickers", "idx_stickers_document", ["document_id"])

    for table_name in ("user_gif_library", "gif_catalog_items"):
        if not _has_table(table_name):
            continue
        _add_column_if_missing(
            table_name,
            sa.Column("document_id", postgresql.UUID(as_uuid=True), nullable=True),
        )
        _ensure_fk(
            table_name,
            f"fk_{table_name}_document_id_media_documents",
            ["document_id"],
            "media_documents",
            ["id"],
            ondelete="SET NULL",
        )
    if _has_table("user_gif_library"):
        _ensure_index(
            "user_gif_library", "idx_user_gif_library_document", ["document_id"]
        )
    if _has_table("gif_catalog_items"):
        _ensure_index(
            "gif_catalog_items", "idx_gif_catalog_document", ["document_id"]
        )


def _static_path(storage_key: str) -> Path | None:
    if not storage_key.startswith("/static/") or ".." in storage_key:
        return None
    relative = storage_key.removeprefix("/static/")
    root = Path(__file__).resolve().parents[2] / "app" / "static"
    candidate = (root / relative).resolve()
    try:
        candidate.relative_to(root.resolve())
    except ValueError:
        return None
    return candidate if candidate.is_file() else None


def _register_static_document(
    *,
    storage_key: str,
    kind: str,
    mime_type: str,
    created_by: object,
    width: object,
    height: object,
    duration_ms: object,
    codec: str | None,
    attributes: dict[str, object],
) -> object | None:
    path = _static_path(storage_key)
    if path is None:
        return None
    try:
        content = path.read_bytes()
    except OSError:
        return None
    if not content:
        return None
    digest = hashlib.sha256(content).hexdigest()
    bind = op.get_bind()
    blob_id = bind.execute(
        sa.text("SELECT id FROM media_blobs WHERE sha256 = :sha256"),
        {"sha256": digest},
    ).scalar_one_or_none()
    if blob_id is None:
        blob_id = uuid4()
        bind.execute(
            sa.text(
                "INSERT INTO media_blobs "
                "(id, sha256, storage_key, mime_type, byte_size, created_at) "
                "VALUES (:id, :sha256, :storage_key, :mime_type, :byte_size, now()) "
                "ON CONFLICT (sha256) DO NOTHING"
            ),
            {
                "id": blob_id,
                "sha256": digest,
                "storage_key": storage_key,
                "mime_type": mime_type,
                "byte_size": len(content),
            },
        )
        blob_id = bind.execute(
            sa.text("SELECT id FROM media_blobs WHERE sha256 = :sha256"),
            {"sha256": digest},
        ).scalar_one_or_none()
    if blob_id is None:
        return None

    document_id = bind.execute(
        sa.text(
            "SELECT id FROM media_documents "
            "WHERE kind = :kind AND primary_blob_id = :blob_id"
        ),
        {"kind": kind, "blob_id": blob_id},
    ).scalar_one_or_none()
    if document_id is None:
        candidate_id = uuid4()
        bind.execute(
            sa.text(
                "INSERT INTO media_documents "
                "(id, kind, primary_blob_id, created_by, width, height, duration_ms, "
                "codec, has_audio, status, revision, attributes, created_at, updated_at) "
                "VALUES (:id, :kind, :blob_id, :created_by, :width, :height, :duration_ms, "
                ":codec, false, 'ready', 1, CAST(:attributes AS jsonb), now(), now()) "
                "ON CONFLICT (kind, primary_blob_id) DO NOTHING"
            ),
            {
                "id": candidate_id,
                "kind": kind,
                "blob_id": blob_id,
                "created_by": created_by,
                "width": width,
                "height": height,
                "duration_ms": duration_ms,
                "codec": codec,
                "attributes": json.dumps(attributes, separators=(",", ":")),
            },
        )
        document_id = bind.execute(
            sa.text(
                "SELECT id FROM media_documents "
                "WHERE kind = :kind AND primary_blob_id = :blob_id"
            ),
            {"kind": kind, "blob_id": blob_id},
        ).scalar_one_or_none()
    return document_id


def _backfill_static_documents() -> None:
    bind = op.get_bind()
    sticker_rows = bind.execute(
        sa.text(
            "SELECT s.id, s.image_url, s.mime_type, s.width, s.height, "
            "p.author_id, p.is_official FROM stickers s "
            "JOIN sticker_packs p ON p.id = s.pack_id "
            "WHERE s.document_id IS NULL AND p.is_official IS TRUE"
        )
    ).mappings()
    for row in sticker_rows:
        storage_key = str(row["image_url"] or "")
        mime = str(row["mime_type"] or mimetypes.guess_type(storage_key)[0] or "image/webp")
        sticker_format = (
            "tgs"
            if mime == "application/x-tgsticker"
            else "video"
            if mime == "video/webm"
            else "static"
        )
        document_id = _register_static_document(
            storage_key=storage_key,
            kind="sticker",
            mime_type=mime,
            created_by=row["author_id"],
            width=row["width"],
            height=row["height"],
            duration_ms=None,
            codec=("tgs" if mime == "application/x-tgsticker" else "vp9" if mime == "video/webm" else None),
            attributes={"official": True, "format": sticker_format},
        )
        if document_id is not None:
            bind.execute(
                sa.text("UPDATE stickers SET document_id = :document_id WHERE id = :id"),
                {"document_id": document_id, "id": row["id"]},
            )

    if not _has_table("gif_catalog_items"):
        return
    gif_rows = bind.execute(
        sa.text(
            "SELECT id, slug, media_url, width, height, duration_ms "
            "FROM gif_catalog_items WHERE document_id IS NULL"
        )
    ).mappings()
    for row in gif_rows:
        storage_key = str(row["media_url"] or "")
        mime = mimetypes.guess_type(storage_key)[0] or "image/gif"
        document_id = _register_static_document(
            storage_key=storage_key,
            kind="animation",
            mime_type=mime,
            created_by=None,
            width=row["width"],
            height=row["height"],
            duration_ms=row["duration_ms"],
            codec="gif" if mime == "image/gif" else None,
            attributes={
                "official": True,
                "provider": "nexus",
                "provider_id": str(row["slug"]),
                "loop": True,
            },
        )
        if document_id is not None:
            bind.execute(
                sa.text(
                    "UPDATE gif_catalog_items SET document_id = :document_id WHERE id = :id"
                ),
                {"document_id": document_id, "id": row["id"]},
            )


def _backfill_pack_hashes() -> None:
    bind = op.get_bind()
    packs = bind.execute(
        sa.text(
            "SELECT id, title, short_name, description, cover_url, author_id, "
            "is_official, status, visibility FROM sticker_packs ORDER BY id"
        )
    ).mappings()
    for pack in packs:
        sticker_rows = bind.execute(
            sa.text(
                "SELECT id, document_id, emoji, image_url, mime_type, width, height, "
                "format, sort_order, keywords FROM stickers "
                "WHERE pack_id = :pack_id ORDER BY sort_order, id"
            ),
            {"pack_id": pack["id"]},
        ).mappings()
        payload = {
            "id": str(pack["id"]),
            "title": pack["title"],
            "short_name": pack["short_name"],
            "description": pack["description"],
            "cover_url": pack["cover_url"],
            "author_id": str(pack["author_id"]) if pack["author_id"] else None,
            "is_official": bool(pack["is_official"]),
            "status": pack["status"],
            "visibility": pack["visibility"],
            "stickers": [
                {
                    "id": str(item["id"]),
                    "document_id": (
                        str(item["document_id"]) if item["document_id"] else None
                    ),
                    "emoji": item["emoji"],
                    "image_url": item["image_url"],
                    "mime_type": item["mime_type"],
                    "width": item["width"],
                    "height": item["height"],
                    "format": item["format"],
                    "sort_order": int(item["sort_order"] or 0),
                    "keywords": sorted(
                        {str(value) for value in (item["keywords"] or [])}
                    ),
                }
                for item in sticker_rows
            ],
        }
        digest = hashlib.sha256(
            json.dumps(
                payload,
                ensure_ascii=False,
                separators=(",", ":"),
                sort_keys=True,
            ).encode("utf-8")
        ).hexdigest()
        bind.execute(
            sa.text(
                "UPDATE sticker_packs SET content_hash = :digest WHERE id = :pack_id"
            ),
            {"digest": digest, "pack_id": pack["id"]},
        )


def upgrade() -> None:
    _create_media_tables()
    _extend_existing_tables()
    _backfill_static_documents()
    _backfill_pack_hashes()


def _drop_column_with_fk(table_name: str, column_name: str) -> None:
    if not _has_table(table_name) or column_name not in _columns(table_name):
        return
    for foreign_key in _inspector().get_foreign_keys(table_name):
        if column_name in list(foreign_key.get("constrained_columns") or []):
            name = foreign_key.get("name")
            if name:
                op.drop_constraint(name, table_name, type_="foreignkey")
    op.drop_column(table_name, column_name)


def downgrade() -> None:
    if _has_table("gif_catalog_items"):
        op.execute("DROP INDEX IF EXISTS idx_gif_catalog_document")
        _drop_column_with_fk("gif_catalog_items", "document_id")
    if _has_table("user_gif_library"):
        op.execute("DROP INDEX IF EXISTS idx_user_gif_library_document")
        _drop_column_with_fk("user_gif_library", "document_id")
    if _has_table("stickers"):
        op.execute("DROP INDEX IF EXISTS idx_stickers_document")
        _drop_column_with_fk("stickers", "document_id")
        if "format" in _columns("stickers"):
            op.drop_column("stickers", "format")
    if _has_table("sticker_packs"):
        op.execute("DROP INDEX IF EXISTS uq_sticker_packs_short_name")
        for name in ("ck_sticker_packs_content_hash", "ck_sticker_packs_revision"):
            if name in _constraint_names("sticker_packs"):
                op.drop_constraint(name, "sticker_packs", type_="check")
        for column_name in ("content_hash", "revision", "short_name"):
            if column_name in _columns("sticker_packs"):
                op.drop_column("sticker_packs", column_name)

    for table_name in (
        "user_media_revisions",
        "message_media",
        "media_document_variants",
        "media_documents",
        "media_blobs",
    ):
        if _has_table(table_name):
            op.drop_table(table_name)
