"""Add complete sticker packs and the private GIF library.

Revision ID: 0046_sticker_gif_library
Revises: 0045_chat_join_requests
Create Date: 2026-07-16

Sticker tables pre-date Alembic in some Nexus installations.  Consequently the
0045 schema in the wild can contain the legacy sticker tables while a database
created only from migrations can contain none of them.  This migration
deliberately reconciles both shapes instead of assuming either one.
"""

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql


revision = "0046_sticker_gif_library"
down_revision = "0045_chat_join_requests"
branch_labels = None
depends_on = None


def _inspector() -> sa.Inspector:
    # Never keep an Inspector across DDL: PostgreSQL is transactional, but an
    # Inspector caches table/column metadata in-process.
    return sa.inspect(op.get_bind())


def _has_table(table_name: str) -> bool:
    return _inspector().has_table(table_name)


def _columns(table_name: str) -> dict[str, dict]:
    return {column["name"]: column for column in _inspector().get_columns(table_name)}


def _constraint_names(table_name: str) -> set[str]:
    inspector = _inspector()
    names: set[str] = set()
    primary_key = inspector.get_pk_constraint(table_name)
    if primary_key.get("name"):
        names.add(primary_key["name"])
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


def _ensure_index(
    table_name: str,
    name: str,
    columns: list[str],
    *,
    postgresql_where: sa.TextClause | None = None,
) -> None:
    indexes = {index["name"]: index for index in _inspector().get_indexes(table_name)}
    current = indexes.get(name)
    expected = list(columns)
    if current is not None and list(current.get("column_names") or []) != expected:
        op.drop_index(name, table_name=table_name)
        current = None
    if current is None:
        op.create_index(
            name,
            table_name,
            columns,
            postgresql_where=postgresql_where,
        )


def _ensure_sticker_pack_table() -> None:
    if not _has_table("sticker_packs"):
        op.create_table(
            "sticker_packs",
            sa.Column("id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("title", sa.String(100), nullable=False),
            sa.Column("description", sa.String(500), nullable=True),
            sa.Column("cover_url", sa.Text(), nullable=True),
            sa.Column("author_id", postgresql.UUID(as_uuid=True), nullable=True),
            sa.Column(
                "is_official",
                sa.Boolean(),
                server_default=sa.text("false"),
                nullable=False,
            ),
            sa.Column("status", sa.String(16), server_default="draft", nullable=False),
            sa.Column(
                "visibility",
                sa.String(16),
                server_default="unlisted",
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
            sa.ForeignKeyConstraint(["author_id"], ["users.id"], ondelete="SET NULL"),
            sa.PrimaryKeyConstraint("id"),
        )

    _add_column_if_missing(
        "sticker_packs", sa.Column("description", sa.String(500), nullable=True)
    )
    _add_column_if_missing("sticker_packs", sa.Column("cover_url", sa.Text(), nullable=True))
    _add_column_if_missing(
        "sticker_packs",
        sa.Column("status", sa.String(16), server_default="draft", nullable=False),
    )
    _add_column_if_missing(
        "sticker_packs",
        sa.Column("visibility", sa.String(16), server_default="unlisted", nullable=False),
    )
    _add_column_if_missing(
        "sticker_packs",
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
    )

    pack_columns = _columns("sticker_packs")
    if "thumbnail_url" in pack_columns:
        op.execute(
            "UPDATE sticker_packs SET cover_url = thumbnail_url "
            "WHERE cover_url IS NULL AND thumbnail_url IS NOT NULL"
        )
    op.execute("UPDATE sticker_packs SET is_official = FALSE WHERE is_official IS NULL")
    op.alter_column(
        "sticker_packs",
        "is_official",
        existing_type=sa.Boolean(),
        nullable=False,
        server_default=sa.text("false"),
    )
    op.execute(
        "UPDATE sticker_packs SET status = 'published', visibility = 'public' "
        "WHERE is_official IS TRUE"
    )
    op.execute(
        "UPDATE sticker_packs SET visibility = 'unlisted' WHERE is_official IS NOT TRUE"
    )
    _ensure_check(
        "sticker_packs",
        "ck_sticker_packs_status",
        "status IN ('draft', 'published', 'archived')",
    )
    _ensure_check(
        "sticker_packs",
        "ck_sticker_packs_visibility",
        "visibility IN ('public', 'unlisted')",
    )
    _ensure_index("sticker_packs", "idx_sticker_packs_author", ["author_id"])
    _ensure_index(
        "sticker_packs",
        "idx_sticker_packs_catalog",
        ["status", "visibility", "created_at"],
    )


def _ensure_stickers_table() -> None:
    if not _has_table("stickers"):
        op.create_table(
            "stickers",
            sa.Column("id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("pack_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("emoji", sa.String(10), nullable=True),
            sa.Column("image_url", sa.Text(), nullable=False),
            sa.Column("file_id", postgresql.UUID(as_uuid=True), nullable=True),
            sa.Column(
                "mime_type", sa.String(100), server_default="image/webp", nullable=False
            ),
            sa.Column("width", sa.Integer(), nullable=True),
            sa.Column("height", sa.Integer(), nullable=True),
            sa.Column(
                "is_animated",
                sa.Boolean(),
                server_default=sa.text("false"),
                nullable=False,
            ),
            sa.Column("sort_order", sa.Integer(), server_default="0", nullable=False),
            sa.Column(
                "keywords",
                postgresql.JSONB(astext_type=sa.Text()),
                server_default=sa.text("'[]'::jsonb"),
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
            sa.ForeignKeyConstraint(["pack_id"], ["sticker_packs.id"], ondelete="CASCADE"),
            sa.ForeignKeyConstraint(["file_id"], ["files.id"], ondelete="CASCADE"),
            sa.PrimaryKeyConstraint("id"),
        )

    _add_column_if_missing(
        "stickers",
        sa.Column("mime_type", sa.String(100), server_default="image/webp", nullable=False),
    )
    _add_column_if_missing("stickers", sa.Column("width", sa.Integer(), nullable=True))
    _add_column_if_missing("stickers", sa.Column("height", sa.Integer(), nullable=True))
    _add_column_if_missing(
        "stickers",
        sa.Column(
            "is_animated", sa.Boolean(), server_default=sa.text("false"), nullable=False
        ),
    )
    _add_column_if_missing(
        "stickers", sa.Column("sort_order", sa.Integer(), server_default="0", nullable=False)
    )
    _add_column_if_missing(
        "stickers",
        sa.Column(
            "keywords",
            postgresql.JSONB(astext_type=sa.Text()),
            server_default=sa.text("'[]'::jsonb"),
            nullable=False,
        ),
    )
    _add_column_if_missing(
        "stickers",
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
    )
    sort_type = _columns("stickers")["sort_order"]["type"]
    op.execute(
        "UPDATE stickers SET sort_order = GREATEST(COALESCE(sort_order, 0), 0)"
    )
    op.alter_column(
        "stickers",
        "sort_order",
        existing_type=sort_type,
        type_=sa.Integer(),
        postgresql_using="sort_order::integer",
        nullable=False,
        server_default=sa.text("0"),
    )
    _ensure_check("stickers", "ck_stickers_sort_order", "sort_order >= 0")
    _ensure_index(
        "stickers", "idx_stickers_pack", ["pack_id", "sort_order", "created_at"]
    )


def _ensure_user_sticker_packs_table() -> None:
    if not _has_table("user_sticker_packs"):
        op.create_table(
            "user_sticker_packs",
            sa.Column("user_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("pack_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("sort_order", sa.Integer(), server_default="0", nullable=False),
            sa.Column(
                "installed_at",
                sa.DateTime(timezone=True),
                server_default=sa.text("now()"),
                nullable=False,
            ),
            sa.Column("last_used_at", sa.DateTime(timezone=True), nullable=True),
            sa.ForeignKeyConstraint(["user_id"], ["users.id"], ondelete="CASCADE"),
            sa.ForeignKeyConstraint(["pack_id"], ["sticker_packs.id"], ondelete="CASCADE"),
            sa.PrimaryKeyConstraint("user_id", "pack_id"),
        )

    _add_column_if_missing(
        "user_sticker_packs",
        sa.Column("sort_order", sa.Integer(), server_default="0", nullable=False),
    )
    # Add nullable first so data from the old added_at column can be copied
    # exactly, rather than being hidden by a now() default.
    _add_column_if_missing(
        "user_sticker_packs",
        sa.Column("installed_at", sa.DateTime(timezone=True), nullable=True),
    )
    _add_column_if_missing(
        "user_sticker_packs",
        sa.Column("last_used_at", sa.DateTime(timezone=True), nullable=True),
    )
    user_pack_columns = _columns("user_sticker_packs")
    if "added_at" in user_pack_columns:
        op.execute(
            "UPDATE user_sticker_packs SET installed_at = added_at "
            "WHERE installed_at IS NULL AND added_at IS NOT NULL"
        )
    op.execute(
        "UPDATE user_sticker_packs SET installed_at = now() WHERE installed_at IS NULL"
    )
    op.execute(
        "UPDATE user_sticker_packs "
        "SET sort_order = GREATEST(COALESCE(sort_order, 0), 0)"
    )
    sort_type = _columns("user_sticker_packs")["sort_order"]["type"]
    op.alter_column(
        "user_sticker_packs",
        "sort_order",
        existing_type=sort_type,
        type_=sa.Integer(),
        postgresql_using="sort_order::integer",
        nullable=False,
        server_default=sa.text("0"),
    )
    op.alter_column(
        "user_sticker_packs",
        "installed_at",
        existing_type=sa.DateTime(timezone=True),
        nullable=False,
        server_default=sa.text("now()"),
    )
    _ensure_check(
        "user_sticker_packs",
        "ck_user_sticker_packs_sort_order",
        "sort_order >= 0",
    )
    _ensure_index(
        "user_sticker_packs",
        "idx_user_sticker_packs_order",
        ["user_id", "sort_order", "installed_at"],
    )


def _ensure_library_tables() -> None:
    if not _has_table("user_favorite_stickers"):
        op.create_table(
            "user_favorite_stickers",
            sa.Column("user_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("sticker_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column(
                "created_at",
                sa.DateTime(timezone=True),
                server_default=sa.text("now()"),
                nullable=False,
            ),
            sa.ForeignKeyConstraint(["user_id"], ["users.id"], ondelete="CASCADE"),
            sa.ForeignKeyConstraint(["sticker_id"], ["stickers.id"], ondelete="CASCADE"),
            sa.PrimaryKeyConstraint("user_id", "sticker_id"),
        )
    _ensure_index(
        "user_favorite_stickers",
        "idx_favorite_stickers_user",
        ["user_id", "created_at"],
    )

    if not _has_table("user_recent_stickers"):
        op.create_table(
            "user_recent_stickers",
            sa.Column("user_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("sticker_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("use_count", sa.Integer(), server_default="1", nullable=False),
            sa.Column(
                "last_used_at",
                sa.DateTime(timezone=True),
                server_default=sa.text("now()"),
                nullable=False,
            ),
            sa.CheckConstraint("use_count > 0", name="ck_recent_stickers_use_count"),
            sa.ForeignKeyConstraint(["user_id"], ["users.id"], ondelete="CASCADE"),
            sa.ForeignKeyConstraint(["sticker_id"], ["stickers.id"], ondelete="CASCADE"),
            sa.PrimaryKeyConstraint("user_id", "sticker_id"),
        )
    _ensure_index(
        "user_recent_stickers",
        "idx_recent_stickers_user",
        ["user_id", "last_used_at"],
    )

    if not _has_table("gif_catalog_items"):
        op.create_table(
            "gif_catalog_items",
            sa.Column("id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("slug", sa.String(80), nullable=False),
            sa.Column("title", sa.String(160), nullable=False),
            sa.Column(
                "keywords",
                postgresql.JSONB(astext_type=sa.Text()),
                server_default=sa.text("'[]'::jsonb"),
                nullable=False,
            ),
            sa.Column("media_url", sa.Text(), nullable=False),
            sa.Column("preview_url", sa.Text(), nullable=False),
            sa.Column("width", sa.Integer(), nullable=False),
            sa.Column("height", sa.Integer(), nullable=False),
            sa.Column("size", sa.BigInteger(), nullable=False),
            sa.Column("duration_ms", sa.Integer(), server_default="0", nullable=False),
            sa.Column("preview_width", sa.Integer(), nullable=False),
            sa.Column("preview_height", sa.Integer(), nullable=False),
            sa.Column("preview_size", sa.BigInteger(), nullable=False),
            sa.Column("sort_order", sa.Integer(), server_default="0", nullable=False),
            sa.Column(
                "is_enabled",
                sa.Boolean(),
                server_default=sa.text("true"),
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
                "width > 0 AND height > 0 AND preview_width > 0 AND preview_height > 0",
                name="ck_gif_catalog_dimensions",
            ),
            sa.CheckConstraint(
                "size > 0 AND preview_size > 0 AND duration_ms >= 0 AND sort_order >= 0",
                name="ck_gif_catalog_values",
            ),
            sa.PrimaryKeyConstraint("id"),
            sa.UniqueConstraint("slug", name="uq_gif_catalog_items_slug"),
        )
    _ensure_index(
        "gif_catalog_items",
        "idx_gif_catalog_enabled_order",
        ["is_enabled", "sort_order", "id"],
    )

    if not _has_table("user_gif_library"):
        op.create_table(
            "user_gif_library",
            sa.Column("id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("user_id", postgresql.UUID(as_uuid=True), nullable=False),
            sa.Column("provider", sa.String(32), server_default="tenor", nullable=False),
            sa.Column("provider_id", sa.String(128), nullable=False),
            sa.Column("title", sa.String(160), nullable=False),
            sa.Column("source_url", sa.Text(), nullable=False),
            sa.Column("preview_source_url", sa.Text(), nullable=False),
            sa.Column("width", sa.Integer(), nullable=False),
            sa.Column("height", sa.Integer(), nullable=False),
            sa.Column("size", sa.BigInteger(), nullable=False),
            sa.Column("duration_ms", sa.Integer(), server_default="0", nullable=False),
            sa.Column("preview_width", sa.Integer(), server_default="0", nullable=False),
            sa.Column("preview_height", sa.Integer(), server_default="0", nullable=False),
            sa.Column("preview_size", sa.BigInteger(), server_default="0", nullable=False),
            sa.Column(
                "is_favorite",
                sa.Boolean(),
                server_default=sa.text("false"),
                nullable=False,
            ),
            sa.Column("use_count", sa.Integer(), server_default="0", nullable=False),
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
            sa.Column("last_used_at", sa.DateTime(timezone=True), nullable=True),
            sa.CheckConstraint(
                "width > 0 AND height > 0", name="ck_user_gif_library_dimensions"
            ),
            sa.CheckConstraint("size > 0", name="ck_user_gif_library_size"),
            sa.CheckConstraint(
                "duration_ms >= 0 AND preview_width >= 0 AND preview_height >= 0 "
                "AND preview_size >= 0 AND use_count >= 0",
                name="ck_user_gif_library_counters",
            ),
            sa.ForeignKeyConstraint(["user_id"], ["users.id"], ondelete="CASCADE"),
            sa.PrimaryKeyConstraint("id"),
            sa.UniqueConstraint(
                "user_id", "provider", "provider_id", name="uq_user_gif_library_provider_item"
            ),
        )
    _ensure_index(
        "user_gif_library",
        "idx_user_gif_library_recent",
        ["user_id", "last_used_at"],
    )
    _ensure_index(
        "user_gif_library",
        "idx_user_gif_library_favorite",
        ["user_id", "updated_at"],
        postgresql_where=sa.text("is_favorite IS TRUE"),
    )


def upgrade() -> None:
    # Alembic's PostgreSQL implementation wraps the whole revision in one
    # transaction.  A failed reconciliation therefore leaves both data and
    # alembic_version at 0045.
    _ensure_sticker_pack_table()
    _ensure_stickers_table()
    _ensure_user_sticker_packs_table()
    _ensure_library_tables()


def downgrade() -> None:
    # New library tables did not exist in the pre-0046 application and are safe
    # to remove.  Legacy sticker tables/columns are intentionally retained: a
    # downgrade must never destroy packs installed before Alembic owned them.
    for table_name in (
        "user_gif_library",
        "gif_catalog_items",
        "user_recent_stickers",
        "user_favorite_stickers",
    ):
        if _has_table(table_name):
            op.drop_table(table_name)

    if _has_table("user_sticker_packs"):
        constraints = _constraint_names("user_sticker_packs")
        if "ck_user_sticker_packs_sort_order" in constraints:
            op.drop_constraint(
                "ck_user_sticker_packs_sort_order",
                "user_sticker_packs",
                type_="check",
            )
        op.execute("DROP INDEX IF EXISTS idx_user_sticker_packs_order")

    if _has_table("stickers"):
        constraints = _constraint_names("stickers")
        if "ck_stickers_sort_order" in constraints:
            op.drop_constraint("ck_stickers_sort_order", "stickers", type_="check")
        op.execute("DROP INDEX IF EXISTS idx_stickers_pack")
        op.create_index("idx_stickers_pack", "stickers", ["pack_id"])
        for column in ("updated_at", "keywords", "is_animated", "height", "width", "mime_type"):
            if column in _columns("stickers"):
                op.drop_column("stickers", column)

    if _has_table("sticker_packs"):
        constraints = _constraint_names("sticker_packs")
        for name in ("ck_sticker_packs_visibility", "ck_sticker_packs_status"):
            if name in constraints:
                op.drop_constraint(name, "sticker_packs", type_="check")
        op.execute("DROP INDEX IF EXISTS idx_sticker_packs_catalog")
        # Only remove replacement columns when the corresponding legacy source
        # still exists.  This keeps a migration-only database usable.
        pack_columns = _columns("sticker_packs")
        removable = ["updated_at", "visibility", "status", "description"]
        if "thumbnail_url" in pack_columns:
            removable.append("cover_url")
        for column in removable:
            if column in _columns("sticker_packs"):
                op.drop_column("sticker_packs", column)
