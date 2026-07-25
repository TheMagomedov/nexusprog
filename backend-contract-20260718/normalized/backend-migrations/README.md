# Backend migrations for GIF, sticker and media-document support

These are exact copies of the final Nexus API Alembic revisions associated
with this handoff:

- `0046_sticker_gif_library.py` — schema, constraints and indexes for sticker
  packs, installation/favorites/recent state and the GIF library;
- `0047_seed_nexus_essentials.py` — official Nexus Essentials sticker pack;
- `0048_seed_nexus_gifs.py` — first-party Nexus GIF catalog;
- `0049_expand_nexus_essentials.py` — expanded official sticker pack;
- `0050_media_documents.py` — canonical media documents, variants and
  per-user library revisions.

They are included for backend deployment review and contract traceability.
They are not client code and must not be run by the iOS application. The
server applies them in order on top of revision `0045_chat_join_requests`
through its normal Alembic deployment process.

Revision `0046` is the final schema-aware variant: PostgreSQL-specific defaults
and types are used only for PostgreSQL, while SQLite-based contract tests use
portable equivalents. The public REST contract remains defined by
`openapi.json`, `GIF_STICKER_API.md` and `MEDIA_DOCUMENTS.md`.
