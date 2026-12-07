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
| `plans`               | Global list of plans (`trial`, `build_core`, …) and their prices. Read-only; changed by migrations.               | CL-81    |
| `features`            | Global feature keys (`build.receipts`, `build.members`, …), each a `flag` or a `limit`. Read-only.                | CL-81    |
| `plan_features`       | Which features each plan includes; `limit_value` null means "on" or "unlimited". Read-only.                       | CL-81    |
| `subscriptions`       | A space's plan, status, trial end and billing provider. At most one current subscription per space.               | CL-81    |
| `space_entitlements`  | **View**: each space's current subscription resolved to its features and limits (used by `has_feature`, CL-93).   | CL-81    |
| `usage_counters`      | How much of a limited feature a space uses, e.g. editor and viewer seats.                                         | CL-81    |
| `audit_log`           | Insert-only change history (who, what, old and new values). Written by triggers (CL-84); updates are blocked.     | CL-81    |
| `templates`           | Starter templates: system ones (`space_id` null, read-only) and an owner's own templates (`space_id` set).        | CL-81    |
| `template_categories` | Phases and categories of a template; copied into a space's categories when the template is applied.               | CL-81    |

## Conventions in use

- Every id is a `uuid` (devices create ids offline, MOB-6).
- `created_at` / `updated_at` on every table. The shared trigger `set_updated_at()` sets `updated_at = now()` on every update, and `updated_by = auth.uid()` on tables that have that column (`spaces`, `space_members`, `member_access`).
- Enumerations are `text` with a `check` constraint, not Postgres enums.
- Invite and transfer **tokens are stored hashed** (`token_hash`); the raw token only ever exists in the link.

## Row-Level Security

RLS is **enabled on every table** in the migration that creates it. Until a table gets its policies (CL-82), it has **no policies and no grants** for the API roles (`anon`, `authenticated`), so nobody can read or write it through the API. Only `service_role` (server-side, secret key) has table access.

Already readable (CL-81): signed-in users can **read** `plans`, `features`, `plan_features` and **system** templates with their categories. Nobody can write them through the API.

`audit_log` is insert-only: a trigger refuses every `update`, even from roles that bypass RLS. Rows are only removed when their whole space is deleted.

## Tests

`supabase/tests/database/` holds pgTAP tests, run with `npx supabase test db` locally and as `db-tests` in CI:

- `01_platform_identity.test.sql` (CL-80): tables exist with RLS on, role / status / scope checks, one owner per space, one pending transfer per space, `updated_at` trigger, profile deleted with its auth user, no raw token columns.
- `02_platform_billing_audit_templates.test.sql` (CL-81): tables exist with RLS on, `features.kind` check, entitlements view, one current subscription per space, signed-in users can read plans / features / system templates but can't write them, `audit_log` can't be updated or deleted.
