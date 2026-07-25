"""Expand the immutable Nexus Essentials official sticker pack.

Revision ID: 0049_expand_nexus_essentials
Revises: 0048_seed_nexus_gifs
Create Date: 2026-07-17
"""

from alembic import op


revision = "0049_expand_nexus_essentials"
down_revision = "0048_seed_nexus_gifs"
branch_labels = None
depends_on = None


PACK_ID = "7f4a8e10-6d65-4b31-9a80-000000000001"
EXISTING_STICKER_IDS = tuple(
    f"7f4a8e10-6d65-4b31-9a80-{number:012d}"
    for number in range(101, 109)
)
NEW_STICKERS = (
    (
        "7f4a8e10-6d65-4b31-9a80-000000000109",
        "angry",
        "😠",
        '["angry","mad","злость","злой","сердитый"]',
        8,
    ),
    (
        "7f4a8e10-6d65-4b31-9a80-000000000110",
        "sad",
        "😢",
        '["sad","cry","грусть","грустно","плач"]',
        9,
    ),
    (
        "7f4a8e10-6d65-4b31-9a80-000000000111",
        "thinking",
        "🤔",
        '["thinking","hmm","думаю","размышление","вопрос"]',
        10,
    ),
    (
        "7f4a8e10-6d65-4b31-9a80-000000000112",
        "thanks",
        "🙏",
        '["thanks","thank you","спасибо","благодарю"]',
        11,
    ),
)
NEW_STICKER_IDS = tuple(item[0] for item in NEW_STICKERS)


def upgrade() -> None:
    # Reassert the canonical pack metadata so databases upgraded from the
    # original eight-item pack receive the dedicated cover as well.
    op.execute(
        f"""
        INSERT INTO sticker_packs (
            id, title, description, cover_url, author_id, is_official,
            status, visibility, created_at, updated_at
        ) VALUES (
            '{PACK_ID}'::uuid,
            'Nexus Essentials',
            'Official Nexus reactions for everyday conversations.',
            '/static/stickers/nexus_essentials/cover.png',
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
            author_id = NULL,
            is_official = TRUE,
            status = 'published',
            visibility = 'public',
            updated_at = now()
        """
    )

    for sticker_id, slug, emoji, keywords, sort_order in NEW_STICKERS:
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
                file_id = NULL,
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
    ids = ",".join(f"'{value}'::uuid" for value in NEW_STICKER_IDS)
    op.execute(f"DELETE FROM stickers WHERE id IN ({ids})")
    op.execute(
        f"""
        UPDATE sticker_packs
        SET cover_url = '/static/stickers/nexus_essentials/hello.png',
            updated_at = now()
        WHERE id = '{PACK_ID}'::uuid
        """
    )
    # The pack and its original 0101-0108 items belong to revision 0047 and
    # must survive a downgrade of this expansion revision.
