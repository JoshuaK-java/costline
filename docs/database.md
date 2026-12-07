# Database & security

What is actually in the database today, table by table. The full target design (every table, the RLS pattern, sync, totals) is in [`design.md`](design.md); this page tracks what the migrations have built so far. Each database card updates it in the same PR.

## Platform tables

| Table                 | What it stores                                                                                                    | Added in |
| --------------------- | ----------------------------------------------------------------------------------------------------------------- | -------- |
| `profiles`            | One row per signed-in user (`id` = `auth.users.id`); name, avatar, `trial_used_at`. Deleted with the auth user.   | CL-80    |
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

## CostLine tables (money layer)

| Table              | What it stores                                                                                                                                  | Added in |
| ------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| `project_groups`   | Groups of projects (SPC-5), e.g. "Spec homes". Owner-managed; names unique per space.                                                           | CL-126   |
| `projects`         | The houses / jobs in a space: name, address, dates, status, type, one group (CL-15). `parent_id` unused (CL-16).                                | CL-126   |
| `project_tags`     | Filter-only labels on projects (SPC-10); never used for access.                                                                                 | CL-126   |
| `categories`       | Phases (`parent_id` null) and categories one level under a phase. Kind, stream, cost code, optional `default_work_type` (CL-12). Owner-managed. | CL-127   |
| `category_aliases` | Old category names kept after a rename or merge (CAT-6, CAT-8), so search still finds them.                                                     | CL-127   |

### Categories & phases (tree model)

- One table holds both levels: a **phase** is a row with `parent_id` null; a **category** points at its phase. Only one level: the `one_level` trigger refuses a parent that has a parent, and moving a phase that has categories under another row.
- Names are unique per space across phases and categories, ignoring case, among live rows (not archived or deleted) (CAT-7).
- **Aliases:** on a rename or merge the old name goes into `category_aliases` (unique per space, ignoring case), so search and import still match it. Aliases are added and removed, never edited.
- `spaces.catch_all_category_id` (CAT-4) has a composite FK to a category of the same space; deleting that category clears it.
- A phase with categories can't be hard-deleted (FK); archive it instead.
- Only the owner creates, renames, archives or deletes phases, categories and aliases (MEM-4c). Members read.

## Conventions in use

- Every id is a `uuid` (devices create ids offline, MOB-6).
- `created_at` / `updated_at` on every table. The shared trigger `set_updated_at()` sets `updated_at = now()` on every update, and `updated_by = auth.uid()` on tables that have that column (`spaces`, `space_members`, `member_access`).
- Enumerations are `text` with a `check` constraint, not Postgres enums.
- Invite and transfer **tokens are stored hashed** (`token_hash`); the raw token only ever exists in the link.

## Row-Level Security

Every table has RLS **enabled and policies** (CL-82). Policies call small helper functions instead of repeating the membership check (why: [ADR 0007](adr/0007-rls-helper-functions.md)). The helpers are `security definer`, `stable`, with an empty `search_path`, and only answer questions about the **current** user:

| Helper                        | True when                                                                                 |
| ----------------------------- | ----------------------------------------------------------------------------------------- |
| `is_space_member(space_id)`   | the user is an **active** member of the space (suspended members count as not a member)   |
| `space_role(space_id)`        | returns `owner` / `editor` / `viewer` for an active member, else null                     |
| `space_is_writable(space_id)` | the space has a current subscription whose trial or period hasn't ended                   |
| `can_edit_space(space_id)`    | owner or editor **and** the space is writable. Viewers never; nobody after the trial ends |
| `shares_space_with(user_id)`  | both users are active members of a common space                                           |
| `storage_space_id(path)`      | first folder of a storage path as a uuid (null if it isn't one, so the path is refused)   |

**Policy pattern**

| Tables                                                                   | Read                                                                | Write                                                                 |
| ------------------------------------------------------------------------ | ------------------------------------------------------------------- | --------------------------------------------------------------------- |
| `profiles`                                                               | own row + people who share a space                                  | own row (update only; created by the first-sign-in trigger)           |
| `spaces`                                                                 | active members                                                      | owner updates (can't change `owner_id`); created by trigger           |
| `space_members`, `space_invites`, `member_access`, `ownership_transfers` | owner: all rows of the space; others: their own rows                | owner only. Can't add a second owner or remove / change the owner row |
| `subscriptions`, `usage_counters`, `space_entitlements` (view)           | active members                                                      | none through the API                                                  |
| `audit_log`                                                              | owner                                                               | none (triggers only, CL-84)                                           |
| `project_groups`                                                         | active members                                                      | owner only                                                            |
| `projects`                                                               | active members (project access, `can_see_project`, comes in CL-108) | create / delete: owner; edit: `can_edit_space` (owner or editor)      |
| `project_tags`                                                           | active members                                                      | add / remove: `can_edit_space`                                        |
| `categories`, `category_aliases`                                         | active members                                                      | owner only                                                            |
| `plans`, `features`, `plan_features`                                     | every signed-in user                                                | none (migrations only)                                                |
| `templates`, `template_categories`                                       | system templates: everyone signed in; owner templates: members      | owner, for their space's templates                                    |
| Storage bucket `attachments` (`<space_id>/<transaction_id>/<file>`)      | active members of the space in the first folder                     | `can_edit_space` of that space (owner / editor, writable)             |

Content tables from Sprint 03 follow the same pattern (design §3): `is_space_member` to read, `can_edit_space` (or `space_role(...) = 'owner'`) to write, and `can_see_project` once project access exists (CL-108).

**Grants.** Auto-grant is off on the hosted projects, so each migration grants table privileges to `authenticated` for exactly what its policies allow. `anon` gets nothing. `service_role` (secret key) bypasses RLS and is for server jobs only, never to serve a user's request.

**Composite foreign keys.** A child row points at `(space_id, parent_id)` → `parent (space_id, id)`, so it can never reference another space's row, even if a policy has a bug. Examples: `member_access (space_id, user_id)` → `space_members`, `member_access (space_id, project_id)` → `projects`, `projects (space_id, group_id)` → `project_groups`, `categories (space_id, parent_id)` → `categories`, `spaces (id, catch_all_category_id)` → `categories`; `template_categories (template_id, parent_id)` → `template_categories (template_id, id)`. Every CostLine table from Sprint 03 adds `unique (space_id, id)` and uses this pattern.

**Checking it:** `npx supabase db advisors` (local) runs Supabase's security and performance checks; it should report nothing.

## Audit log

`audit_log` answers "who changed this, when, and what was it before?" (RCP-4, MEM-9, CAT-6). It's written **only by the database**: the trigger function `audit_row()` runs after every insert, update and delete on an audited table, so no app code can forget to log (CL-84).

**A row contains:** `space_id`, `actor_id` (the signed-in user, `auth.uid()`; empty for system changes such as the first-sign-in trigger or a cleanup job), `entity` (table name), `entity_id` (the row's `id`, or `user_id` for `space_members`), `action` (`insert` / `update` / `delete`; `rename` / `merge` / `import` / `restore` are written by the RPCs that do those), `old` and `new` (the whole row as JSON; `old` is empty on insert, `new` on delete), `created_at`.

**Rules:**

- Insert-only. Users have no insert / update / delete rights on it, and a trigger refuses every `update`, even for roles that bypass RLS.
- Only the **space owner** can read it (design §3).
- An update that changes nothing except `updated_at` / `updated_by` writes no entry.
- When a whole space is deleted, its audit rows go with it, and the cascaded deletes of its rows aren't logged.
- `attachments` rows hold metadata only (path, name, type, size), so their entries never contain file contents.

**Audited tables.** Attach the trigger in the **same migration that creates the table**:

```sql
create trigger audit after insert or update or delete on public.<table>
  for each row execute function public.audit_row();
```

| Table              | Audited        |
| ------------------ | -------------- |
| `space_members`    | ✅ CL-84       |
| `projects`         | ✅ CL-126      |
| `project_groups`   | ✅ CL-126      |
| `categories`       | ✅ CL-127      |
| `category_aliases` | ✅ CL-127      |
| `transactions`     | ☐ when created |
| `allocations`      | ☐ when created |
| `attachments`      | ☐ when created |
| `counterparties`   | ☐ when created |
| `saved_views`      | ☐ when created |
| import runs        | ☐ when created |

## First sign-in (AUTH-3)

A database trigger, not app code, sets up a new account (CL-88): `on_auth_user_created` runs `handle_new_user()` **after insert on `auth.users`**, in the same transaction as the sign-up. So it can't be skipped, and it works the same for every sign-in path (Google now, Apple later).

For a brand-new user it creates:

1. a **profile**: `display_name` from the provider's `full_name` (or `name`), `avatar_url` from `avatar_url` (or `picture`), and `trial_used_at = now()`;
2. a **space** called "My space" (USD; the Welcome screen, CL-170, lets them rename it), owned by them;
3. an **owner membership** (active);
4. a **subscription** on plan `trial`, status `trialing`, ending **14 days** later.

Signing in again doesn't insert into `auth.users`, so nothing new is created. If a profile already exists for the id, the trigger does nothing.

**One trial per person (MEM-6d):** `profiles.trial_used_at` records it, so later spaces (e.g. after an ownership transfer) can check it instead of starting another trial.

**If the trigger fails, the sign-up fails.** It only inserts four rows; `05_first_sign_in.test.sql` covers it. The `trial` plan row comes from the same migration (CL-96 adds the other plans and features).

**Local test users** (`supabase/seed.sql`): `owner@example.test` (Olivia Owner, space "Sample Build"), `editor@example.test`, `viewer@example.test`, made up, with fixed ids `00000000-0000-4000-8000-00000000000{1,2,3}`. The trigger gives each their own "My space"; the editor and viewer are also members of Sample Build.

## Identifying users (AUTH-4)

**A user is their account id, `auth.users.id` (a uuid), never their email** (CL-89). Emails change, and Apple's relay addresses look random, so data must stay attached to the id.

- Every column that points at a person is a `uuid` referencing `profiles(id)` / `auth.users(id)`: `owner_id`, `user_id`, `actor_id`, `from_user`, `to_user`, `created_by`, `updated_by`, `accepted_by`.
- The only email columns are **contact addresses**: `space_invites.email` and `ownership_transfers.to_email`, where the link was sent. Accepting uses the **token** (MEM-2), never a match on email.
- App code gets the current user from `supabase.auth.getUser()` / `getClaims()` and uses `user.id` (`claims.sub`). Look users up by email only when **sending** an invite.
- RLS policies use `auth.uid()`, so an email change at Google keeps the same space and data.
- PR template rule: "No logic keyed on email". `06_user_identity.test.sql` checks the schema rules and that an email change keeps the same account.

## Isolation test (acceptance test 5)

`supabase/tests/database/10_rls_isolation.test.sql` proves that **one user can never read or change another user's data** (CL-83). It runs locally with `npx supabase test db` and on every PR as the required `db-tests` check, so a policy mistake blocks the merge.

**What it does:** Alice and Bob each own a space. Bob gets a row in every space-scoped table and a file in `attachments/<bob space>/…`. Signed in as Alice, the test checks that:

- every table returns **0 of Bob's rows** (and Alice does see her own space, so "0 rows" isn't an accident);
- every **insert, update and delete** into Bob's space is refused (permission / RLS error) or changes 0 rows. The helper `isolation_tests.blocked()` re-raises any other error, so a typo can't pass as "refused";
- she can't list, download, upload or change Bob's files;
- Bob's data is unchanged afterwards;
- **coverage:** every public table or view with a `space_id` column is listed in the test. A new table that isn't added makes this check fail.

**What a failure looks like:** `# Failed test 9: "Alice reads 0 rows of Bob's space: space_invites"` with the rows she could see. That means a policy is too open. Fix the policy, never the test. Tested by temporarily adding `create policy … using (true)` on `space_invites`; the test failed as expected.

Note: Postgres only lets a user update or delete rows they can also **read**, so a write policy that's too open is usually hidden by a correct read policy. Write rules for a user's **own** space are covered by `03_rls_platform.test.sql`.

**Adding a table (every new table, from Sprint 03):**

1. Give Bob a row in it in the _Arrange_ part.
2. Add its name to the read list (`unnest(array[...])`) **and** to the coverage list at the end.
3. Add an insert, an update and a delete line to the write list.
4. Increase `plan(n)` by the number of new checks.

## Tests

`supabase/tests/database/` holds pgTAP tests, run with `npx supabase test db` locally and as `db-tests` in CI:

- `01_platform_identity.test.sql` (CL-80): tables exist with RLS on, role / status / scope checks, one owner per space, one pending transfer per space, `updated_at` trigger, profile deleted with its auth user, no raw token columns.
- `02_platform_billing_audit_templates.test.sql` (CL-81): tables exist with RLS on, `features.kind` check, entitlements view, one current subscription per space, signed-in users can read plans / features / system templates but can't write them, `audit_log` can't be updated or deleted.
- `03_rls_platform.test.sql` (CL-82): every public table has RLS and a policy; `anon` sees nothing; another space's owner sees none of space A (spaces, members, subscription, audit log, profiles, files, templates) and can't upload there; viewer reads but can't write; editor uploads files but can't manage members, invites or billing; suspended member sees nothing; owner manages members but can't add a second owner or remove themself; composite FK refuses access rows for non-members; after the trial ends uploads stop but reads work.
- `04_audit_log.test.sql` (CL-84): insert / update / delete each write one entry with the actor and old / new values; `updated_at`-only updates write nothing; users can't insert, update or delete entries or call `audit_row()`; another space's owner sees nothing; deleting a space still works.
- `05_first_sign_in.test.sql` (CL-88): a new user gets exactly one profile, space, owner membership and 14-day trial; name / picture fallbacks; signing in again creates nothing; the new user can use their space.
- `06_user_identity.test.sql` (CL-89): user columns are uuids, no key uses an email column, email only in invite / transfer addresses, an email change keeps the same space and profile.
- `07_plans_features.test.sql` (CL-96): the plan × feature table in [`entitlements.md`](entitlements.md), no Release 2 keys in any plan, a new user's trial limits.
- `08_projects.test.sql` (CL-126): project defaults, status check, no parts yet, unique names, composite group FK, audit entries, owner / editor / viewer rights, `member_access` FKs.
- `09_categories.test.sql` (CL-127): defaults, case-insensitive unique names, one-level rule, `default_work_type` check, composite FKs, unique aliases, audit entries, owner-only writes, catch-all FK.
- `10_rls_isolation.test.sql` (CL-83): see _Isolation test_ above.

Tests that insert their own users delete the automatic "My space" first, because the first-sign-in trigger creates one for every new auth user.
