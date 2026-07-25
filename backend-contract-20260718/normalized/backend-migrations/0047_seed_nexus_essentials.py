"""Seed the immutable Nexus Essentials official sticker pack.

Revision ID: 0047_seed_nexus_essentials
Revises: 0046_sticker_gif_library
Create Date: 2026-07-16
"""

from alembic import op


revision = "0047_seed_nexus_essentials"
down_revision = "0046_sticker_gif_library"
branch_labels = None
depends_on = None


PACK_ID = "7f4a8e10-6d65-4b31-9a80-000000000001"
STICKER_IDS = (
    "7f4a8e10-6d65-4b31-9a80-000000000101",
    "7f4a8e10-6d65-4b31-9a80-000000000102",
    "7f4a8e10-6d65-4b31-9a80-000000000103",
    "7f4a8e10-6d65-4b31-9a80-000000000104",
    "7f4a8e10-6d65-4b31-9a80-000000000105",
    "7f4a8e10-6d65-4b31-9a80-000000000106",
    "7f4a8e10-6d65-4b31-9a80-000000000107",
    "7f4a8e10-6d65-4b31-9a80-000000000108",
)


def upgrade() -> None:
    op.execute(
        f"""
        INSERT INTO sticker_packs (
            id, title, description, cover_url, author_id, is_official,
            status, visibility, created_at, updated_at
        ) VALUES (
            '{PACK_ID}'::uuid,
            'Nexus Essentials',
            'Official Nexus reactions for everyday conversations.',
            '/static/stickers/nexus_essentials/hello.png',
            NULL,
            TRUE,
            'published',
            'public',
            now(),
            now()
        )
        ON CONFLICT (id) DO UPDATE SET
            title = EXCLUDED.title,
            description = EXCLUDED.description,
            cover_url = EXCLUDED.cover_url,
            is_official = TRUE,
            status = 'published',
            visibility = 'public',
            updated_at = now()
        """
    )

    items = (
        (STICKER_IDS[0], "hello", "👋", '["hello","hi","привет","здравствуй"]'),
        (STICKER_IDS[1], "laugh", "😂", '["laugh","lol","смех","смешно"]'),
        (STICKER_IDS[2], "love", "❤️", '["love","heart","любовь","сердце"]'),
        (STICKER_IDS[3], "like", "👍", '["like","yes","нравится","да"]'),
        (STICKER_IDS[4], "wow", "😮", '["wow","surprise","вау","удивление"]'),
        (STICKER_IDS[5], "comfort", "🤗", '["comfort","hug","поддержка","объятие"]'),
        (STICKER_IDS[6], "party", "🎉", '["party","celebrate","праздник","ура"]'),
        (STICKER_IDS[7], "sleep", "😴", '["sleep","night","сон","спокойной ночи"]'),
    )
    for sort_order, (sticker_id, slug, emoji, keywords) in enumerate(items):
        image_url = f"/static/stickers/nexus_essentials/{slug}.png"
        op.execute(
            f"""
            INSERT INTO stickers (
                id, pack_id, emoji, image_url, file_id, mime_type, width,
                height, is_animated, sort_order, keywords, created_at, updated_at
            ) VALUES (
                '{sticker_id}'::uuid,
                '{PACK_ID}'::uuid,
                '{emoji}',
                '{image_url}',
                NULL,
                'image/png',
                512,
                512,
                FALSE,
                {sort_order},
                '{keywords}'::jsonb,
                now(),
                now()
            )
            ON CONFLICT (id) DO UPDATE SET
                pack_id = EXCLUDED.pack_id,
                emoji = EXCLUDED.emoji,
                image_url = EXCLUDED.image_url,
                mime_type = EXCLUDED.mime_type,
                width = EXCLUDED.width,
                height = EXCLUDED.height,
                is_animated = FALSE,
                sort_order = EXCLUDED.sort_order,
                keywords = EXCLUDED.keywords,
                updated_at = now()
            """
        )


def downgrade() -> None:
    ids = ",".join(f"'{value}'::uuid" for value in STICKER_IDS)
    op.execute(f"DELETE FROM stickers WHERE id IN ({ids})")
    op.execute(f"DELETE FROM sticker_packs WHERE id = '{PACK_ID}'::uuid")
