# ADR-0003: Versioned SQLite persistence behind repositories

Status: Provisional; production activation blocked by U-006/U-009  
Date: 2026-07-15

## Context

Nexus requires account isolation, partial updates, durable outbox/transfer
checkpoints, tombstones, cursor pagination, FTS, deterministic migrations and
100k-message tests. The legacy client does not expose one authoritative database
that can simply be reused.

## Decision

Use SQLite in WAL mode behind actor-owned repository implementations. Domain
models never become database rows, and UI never imports persistence. Schema
migrations are ordered, transactional, resumable where external files are
involved, and recorded with integrity metadata. Every table carries account
scope and stable server/client identifiers. Deletes use tombstones until server
reconciliation makes physical cleanup safe.

The foundation may use the OS SQLite module directly to remain dependency-light.
Before production schema freeze, benchmark and review direct SQLite versus GRDB
7.x using migration control, FTS, observation, strict concurrency, SQLCipher,
testability, binary size and team maintenance cost. GRDB is favored if it passes
the dependency/security review; the repository boundary makes the choice
replaceable.

## Security

Database files use an approved iOS File Protection class. Tokens/keys never live
in SQLite. One-time/protected assets use a separate encrypted store and key
hierarchy. SQLCipher is not silently assumed to provide E2EE.

