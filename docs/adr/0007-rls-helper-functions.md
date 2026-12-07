# 0007 – Row-Level Security through helper functions

Date: 2026-12-06 · Status: Proposed · Card: CL-82

## Context

Every CostLine table holds one space's data, and a user may belong to several spaces with different roles (owner, editor, viewer), be suspended, or (from Sprint 12) see only some projects. The database itself must refuse rows from a space the user doesn't belong to, even if app code has a bug, and the same rules must decide what reaches the phone during offline sync ([ADR 0006](0006-offline-sync-dexie.md)).

Policies can either repeat the membership check inline (`exists (select 1 from space_members …)`) or call shared functions.

## Decision

Policies call a few **helper functions**, `language sql stable security definer set search_path = ''`:

| Helper                        | True when                                                                |
| ----------------------------- | ------------------------------------------------------------------------ |
| `is_space_member(space_id)`   | the user is an **active** member (any role)                              |
| `space_role(space_id)`        | returns the active role, or null                                         |
| `can_edit_space(space_id)`    | owner or editor **and** the space has a current subscription (ENT-3)     |
| `shares_space_with(user_id)`  | both are active members of a common space (display names)                |
| `storage_space_id(path)`      | (not a check) the first folder of a storage path as a uuid, or null      |
| `can_see_project(project_id)` | added with the projects table and member access (Sprint 03 / 12, CL-108) |

Every policy follows the table kinds in `docs/design.md` §3. `auth.uid()` is always wrapped as `(select auth.uid())` so it runs once per statement. Table privileges are granted explicitly in the migration that adds the policies (auto-grant is off on the hosted projects); `anon` gets nothing.

**Composite foreign keys** back the policies up: a child row references `(space_id, parent_id)` → `parent (space_id, id)`, so even a policy bug can't link rows across spaces.

## Options considered

- **Inline checks in every policy:** no extra functions, but the same sub-select is copied into dozens of policies, so adding project access (MEM-4) or the "subscription ended" rule (ENT-3) would mean editing all of them. A policy on `space_members` that queries `space_members` also recurses into itself.
- **Helper functions (chosen):** one place to change each rule; `security definer` reads `space_members` as the table owner, which avoids recursion; `stable` lets Postgres cache the result within a statement. Risk: a `security definer` function runs with the owner's rights, so each helper only answers a yes/no question about the **current** user and pins `search_path`.
- **Custom JWT claims** (space ids and roles inside the token): fastest reads, but the token is only refreshed hourly, so removing a member wouldn't take effect at once (MEM-5 requires it does).

## Consequences

- New tables copy the pattern: `is_space_member` for select, `can_edit_space` / `space_role(...) = 'owner'` for writes, plus a pgTAP test in `supabase/tests/`.
- Per-row helper calls cost some speed; the indexes `space_members (user_id, space_id)` keep them cheap. CL-108 measures with 2,000 receipts (design §8).
- The Supabase **secret key bypasses RLS**: it's only for server jobs (cleanup, billing webhooks), never to serve a user's request.
