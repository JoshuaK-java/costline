# 0006 – Offline storage and sync: Dexie with our own sync code

Date: 2026-12-05 · Status: Accepted · Card: CL-22

## Context

CostLine must work **offline on an iPhone** (MOB-4 – MOB-7): view the dashboard, add receipts with photos, and sync when the connection is back. The library that keeps data on the device and syncs it with Supabase shapes the data access code everywhere and the Sprint 14 work (CL-211 – CL-214).

Expected size at first: one space, about 2,000 receipts.

## Decision

**Dexie 4** (a wrapper around the browser's IndexedDB) with CostLine's **own sync code**. No PowerSync.

How sync works (details in `docs/design.md`, CL-21):

- **Pull:** normal Supabase queries for rows changed since the last sync (`updated_at`, set by a trigger). **RLS decides what reaches the phone**, so there is one set of access rules.
- **Deletes:** synced tables use soft delete (`deleted_at`). Where rows are really deleted, a small tombstones table (`table, id, space_id, deleted_at`) records them so the phone can remove them too.
- **Push:** a local **outbox** table, sent in order with retries; **last edit wins** (CL-212, CL-214).
- **IDs** are created on the device (`crypto.randomUUID()`, CL-213); server writes are idempotent (`on conflict (id)`).
- **Cleanup:** when access is removed, the space is switched or the user signs out, local rows the server no longer returns are deleted (CL-90, CL-107, CL-115).

## Options considered

- **PowerSync**: a sync service for Postgres/Supabase that keeps a local SQLite database in sync, with an upload queue and partial sync built in. But the free plan deactivates projects after a week of inactivity and Pro starts at $49/month; the access rules would have to be written a second time in its sync rules, next to RLS, and could drift; and it's one more outside service to set up and pay for.
- **Dexie + own sync (chosen)**: free, mature, no extra service, and RLS stays the only access rules. We write and test the outbox, retries, delta pull and cleanup ourselves.

The PowerSync spike was skipped: the cost and the duplicated access rules ruled it out. A short Dexie smoke test (save offline → reconnect → row reaches Supabase) opens CL-211.

## Consequences

- Every synced table needs `updated_at` (trigger-maintained) and `deleted_at`, or a tombstone when rows are hard-deleted. CL-21's data model includes this.
- The sync code is ours to own: it needs tests for the outbox order, retries, duplicate pushes and cleanup.
- iOS Safari can evict website storage when the PWA isn't used for a while (installed PWAs fare better). The device copy is a cache that can always be re-synced, never the only copy of a receipt.
- **Revisit** if CostLine grows to many users or much more data, or the sync code becomes a source of bugs: PowerSync is the upgrade path.
