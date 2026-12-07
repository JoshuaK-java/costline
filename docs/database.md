# Database & security

What is actually in the database today, table by table. The full target design (every table, the RLS pattern, sync, totals) is in [`design.md`](design.md); this page tracks what the migrations have built so far. Each database card updates it in the same PR.

## Platform tables

| Table                 | What it stores                                                                                                    | Added in |
| --------------------- | ----------------------------------------------------------------------------------------------------------------- | -------- |
| `profiles`            | One row per signed-in user (`id` = `auth.users.id`); name and avatar. Deleted with the auth user.                 | CL-80    |
| `spaces`              | A private account area: name, owner, currency, time zone. Soft-deleted with `deleted_at`.                         | CL-80    |
| `space_members`       | Who belongs to a space and their role (owner / editor / viewer) and status (active / suspended). One owner each.  | CL-80    |
| `space_invites`       | Pending invitations: email, role, project access to grant, expiry (7 days). Stores only the **hash** of the link. | CL-80    |
| `member_access`       | Which projects a member can see: one `all` row, or one row per project group or project.                          | CL-80    |
| `ownership_transfers` | A pending hand-over of a space to someone else, and what the old owner becomes. One pending per space; hash only. | CL-80    |

## Conventions in use

- Every id is a `uuid` (devices create ids offline, MOB-6).
- `created_at` / `updated_at` on every table. The shared trigger `set_updated_at()` sets `updated_at = now()` on every update, and `updated_by = auth.uid()` on tables that have that column (`spaces`, `space_members`, `member_access`).
- Enumerations are `text` with a `check` constraint, not Postgres enums.
- Invite and transfer **tokens are stored hashed** (`token_hash`); the raw token only ever exists in the link.

## Row-Level Security

RLS is **enabled on every table** in the migration that creates it. Until a table gets its policies (CL-82), it has **no policies and no grants** for the API roles (`anon`, `authenticated`), so nobody can read or write it through the API. Only `service_role` (server-side, secret key) has table access.

## Tests

`supabase/tests/database/` holds pgTAP tests, run with `npx supabase test db` locally and as `db-tests` in CI:

- `01_platform_identity.test.sql` (CL-80): tables exist with RLS on, role / status / scope checks, one owner per space, one pending transfer per space, `updated_at` trigger, profile deleted with its auth user, no raw token columns.
