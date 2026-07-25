"""Seed the immutable first-party Nexus GIF reaction catalog.

Revision ID: 0048_seed_nexus_gifs
Revises: 0047_seed_nexus_essentials
Create Date: 2026-07-16
"""

from alembic import op


revision = "0048_seed_nexus_gifs"
down_revision = "0047_seed_nexus_essentials"
branch_labels = None
depends_on = None


GIF_IDS = (
    "7f4a8e20-6d65-4b31-9a80-000000000201",
    "7f4a8e20-6d65-4b31-9a80-000000000202",
    "7f4a8e20-6d65-4b31-9a80-000000000203",
    "7f4a8e20-6d65-4b31-9a80-000000000204",
    "7f4a8e20-6d65-4b31-9a80-000000000205",
    "7f4a8e20-6d65-4b31-9a80-000000000206",
)


def upgrade() -> None:
    items = (
        (GIF_IDS[0], "nexus_wave", "Привет!", "wave", 202371, '["hello","hi","wave","привет","пока"]'),
        (GIF_IDS[1], "nexus_laugh", "Очень смешно", "laugh", 188330, '["laugh","lol","funny","смех","смешно"]'),
        (GIF_IDS[2], "nexus_love", "С любовью", "love", 159060, '["love","heart","любовь","сердце"]'),
        (GIF_IDS[3], "nexus_party", "Празднуем!", "party", 194937, '["party","celebrate","праздник","ура"]'),
        (GIF_IDS[4], "nexus_wow", "Вот это да!", "wow", 168874, '["wow","surprise","вау","удивление"]'),
        (GIF_IDS[5], "nexus_sleep", "Спокойной ночи", "sleep", 188711, '["sleep","night","сон","спокойной ночи"]'),
    )
    for sort_order, (gif_id, slug, title, filename, size, keywords) in enumerate(items):
        url = f"/static/gifs/nexus_reactions/{filename}.gif"
        op.execute(
            f"""
            INSERT INTO gif_catalog_items (
                id, slug, title, keywords, media_url, preview_url, width,
                height, size, duration_ms, preview_width, preview_height,
                preview_size, sort_order, is_enabled, created_at, updated_at
            ) VALUES (
                '{gif_id}'::uuid,
                '{slug}',
                '{title}',
                '{keywords}'::jsonb,
                '{url}',
                '{url}',
                384,
                384,
                {size},
                1510,
                384,
                384,
                {size},
                {sort_order},
                TRUE,
                now(),
                now()
            )
            ON CONFLICT (id) DO UPDATE SET
                slug = EXCLUDED.slug,
                title = EXCLUDED.title,
                keywords = EXCLUDED.keywords,
                media_url = EXCLUDED.media_url,
                preview_url = EXCLUDED.preview_url,
                width = EXCLUDED.width,
                height = EXCLUDED.height,
                size = EXCLUDED.size,
                duration_ms = EXCLUDED.duration_ms,
                preview_width = EXCLUDED.preview_width,
                preview_height = EXCLUDED.preview_height,
                preview_size = EXCLUDED.preview_size,
                sort_order = EXCLUDED.sort_order,
                is_enabled = TRUE,
                updated_at = now()
            """
        )


def downgrade() -> None:
    ids = ",".join(f"'{value}'::uuid" for value in GIF_IDS)
    op.execute(f"DELETE FROM gif_catalog_items WHERE id IN ({ids})")
