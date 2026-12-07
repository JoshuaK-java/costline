# CostLine technical design

Status: **Draft for Release 1** · 2026-12-05 · Card: CL-21

How CostLine fits together: the parts of the system, the tables, the security rules, offline sync, files and totals. Sprint 02 onward builds the database from this page, so a change to the data model starts here (and in the card that builds it).

Sources: [requirements](requirements.md) (§5–§8 and §10, with every decision up to 2026-12-05), the Decision log (YouTrack CL-A-4) and the decision notes on this card. Related ADRs: [0002 stack](adr/0002-stack-nextjs-supabase-vercel.md), [0004 Supabase keys](adr/0004-supabase-new-api-keys.md), [0006 offline sync with Dexie](adr/0006-offline-sync-dexie.md).

Contents:

1. [Architecture](#1-architecture)
2. [Data model](#2-data-model)
3. [Security (RLS)](#3-security-rls)
4. [Entitlements](#4-entitlements)
5. [Offline and sync](#5-offline-and-sync)
6. [Files](#6-files)
7. [Totals](#7-totals)
8. [Open risks](#8-open-risks)

Plus: [Choices made in this doc](#choices-made-in-this-doc) (for the owner to check), [Release 2 groundwork](#release-2-groundwork) and [Checked against the requirements](#checked-against-the-requirements).

---

## 1. Architecture

```mermaid
flowchart LR
  subgraph Device["iPhone (installed PWA) / desktop browser"]
    UI["Next.js client<br/>React + Tailwind + shadcn/ui"]
    SW["Service worker (Serwist)<br/>app shell cache"]
    DX[("Dexie / IndexedDB<br/>cached rows, outbox,<br/>photos waiting to upload")]
    UI <--> DX
    SW -.serves app offline.-> UI
  end

  subgraph Vercel["Vercel"]
    NX["Next.js 16 server<br/>Server Components, Server Actions,<br/>route handlers, proxy"]
    CRON["Vercel Cron<br/>(daily cleanup)"]
  end

  subgraph Supabase["Supabase (dev / prod projects, us-east-1)"]
    AUTH["Auth<br/>(Google)"]
    DB[("Postgres<br/>RLS on every table,<br/>views + RPC functions")]
    ST[("Storage<br/>private bucket 'attachments'")]
  end

  SENTRY["Sentry"]
  MAIL["Email provider<br/>(CL-24)"]
  GH["GitHub Actions<br/>CI + migrate workflow"]

  UI -- "session cookie, pages,<br/>Server Actions" --> NX
  UI -- "supabase-js + publishable key<br/>(reads, sync pull, save_receipt RPC)" --> DB
  UI -- "upload / signed URLs" --> ST
  UI -- "Google sign-in" --> AUTH
  NX -- "user session (RLS applies)" --> DB
  NX -. "secret key: admin jobs only" .-> DB
  NX -. "secret key: admin jobs only" .-> ST
  CRON --> NX
  NX --> MAIL
  UI -- "errors via /monitoring tunnel" --> NX
  NX --> SENTRY
  GH -- "migrations on merge to main" --> DB
```

**Rules of the road**

- **The database is the guard.** Every request that serves a user runs **as that user** (Supabase session, publishable key), so Row-Level Security decides what they can read and write, whether the request comes from the browser, a Server Component or a Server Action. App code and UI checks are for usability, never the only check.
- **The secret key** (`SUPABASE_SECRET_KEY`, server only, read through `lib/env.ts`) bypasses RLS. It is used only by admin jobs that have no user to act as: the daily cleanup (trash purge, orphan files), account and space deletion, and sending emails. Never to serve a user's request.
- **Reads** go straight to Postgres through supabase-js (tables and views, filtered by RLS). Server Components use the server client (`lib/supabase/server.ts`); the sync engine on the device uses the browser client.
- **Writes** that touch several tables (a receipt with its allocations and attachments, a category merge, applying a template, accepting an invite) go through **Postgres functions called as RPC**, so they are atomic and the rules live in one place. Simple single-row writes (rename a vendor, reorder phases) are plain table writes that RLS checks.
- **Server Actions** wrap the RPCs for the online UI; the offline outbox calls the same RPCs directly. One write path, online or offline.
- **Environments:** local (Supabase CLI + Docker), preview (Vercel preview + Supabase **dev**), production (`main` + Supabase **prod**). Schema changes only through migrations in `supabase/migrations/` ([runbook](runbooks/migrations.md)).
- **Errors** go to Sentry from browser, server and edge, without personal data or Session Replay.

## 2. Data model

### Conventions (every table, unless listed as an exception)

| Rule                   | Detail                                                                                                                                                   |
| ---------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Primary key            | `id uuid primary key default gen_random_uuid()`. The device may send its own id (MOB-6).                                                                 |
| Space                  | `space_id uuid not null`, plus `unique (space_id, id)` so children can point at it.                                                                      |
| Composite foreign keys | A child references `(space_id, parent_id)` → `parent(space_id, id)`. A row can never point at another space's row.                                       |
| Timestamps             | `created_at timestamptz not null default now()`, `updated_at timestamptz not null default now()`, kept current by the shared `set_updated_at()` trigger. |
| Who                    | `created_by uuid default auth.uid()` → `profiles`. Tables users edit also get `updated_by` (MEM-9, set by the same trigger).                             |
| Soft delete            | Deletable rows have `deleted_at timestamptz`. Queries and views filter `deleted_at is null`. Hard deletes write a **tombstone** (§5).                    |
| Money                  | `numeric(12,2)`; never float. One currency per space (`spaces.currency`).                                                                                |
| Enumerations           | `text` with a `check (...)` constraint, not Postgres enums (easier to extend in a migration).                                                            |
| Names                  | Unique per space, case-insensitive: `unique index ... (space_id, lower(name)) where deleted_at is null`.                                                 |
| RLS                    | Enabled in the same migration that creates the table. No table is reachable through the API until a migration grants it (auto-grant is off).             |

Exceptions: `profiles` (one per user, no space), `spaces` (its own `id` is the space), and the global system tables `plans`, `features`, `plan_features` and system `templates` (read-only, changed only by migrations).

### Platform tables

| Table                 | Columns (beyond the conventions)                                                                                                                                       | Notes                                                                                                                                                  |
| --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `profiles`            | `id` = `auth.users.id` (on delete cascade), `display_name`, `avatar_url`                                                                                               | Created by the first-sign-in trigger. Users are identified by id, never email (AUTH-4).                                                                |
| `spaces`              | `name`, `owner_id` → profiles, `currency text default 'USD'`, `time_zone text`, `catch_all_category_id` (CAT-4), `deleted_at`                                          | `owner_id` mirrors the one `owner` row in `space_members`.                                                                                             |
| `space_members`       | pk `(space_id, user_id)`, `role` owner / editor / viewer, `status` active / suspended                                                                                  | Exactly one owner per space (`unique (space_id) where role = 'owner'`). Index `(user_id, space_id)`.                                                   |
| `space_invites`       | `email`, `role`, `token_hash`, `access jsonb`, `expires_at` (7 days), `status` pending / accepted / expired / cancelled, `accepted_by`, `accepted_at`                  | Only the **hash** of the link token is stored. `access` holds the project access picked on the invite form; it becomes `member_access` rows on accept. |
| `member_access`       | `user_id`, `scope` all / group / project, `group_id`, `project_id`                                                                                                     | One `all` row, or one row per group or project. Check: exactly the column matching `scope` is set. Composite FKs to `project_groups` / `projects`.     |
| `ownership_transfers` | `from_user`, `to_user`, `to_email`, `token_hash`, `previous_owner_role` editor / viewer / leave, `status`, `expires_at`, `accepted_at`                                 | At most one pending per space.                                                                                                                         |
| `plans`               | `id text` pk (`trial`, `build_core`; later `build_pro`, `build_business`), `name`, `price_monthly`, `price_yearly`, `active`                                           | Global. Prices 0/null in Release 1 ("Free during beta").                                                                                               |
| `features`            | `key text` pk (`build.receipts`, …), `description`, `kind` flag / limit                                                                                                | Global.                                                                                                                                                |
| `plan_features`       | pk `(plan_id, feature_key)`, `limit_value int`                                                                                                                         | Global. `null` = flag on / unlimited.                                                                                                                  |
| `subscriptions`       | `plan_id`, `status` trialing / active / past_due / canceled / expired, `trial_ends_at`, `current_period_end`, `provider` none / stripe / app_store, `provider_ref`     | One current row per space.                                                                                                                             |
| `space_entitlements`  | **view**: space → current plan → feature keys and limits                                                                                                               | Used by `has_feature` (§4).                                                                                                                            |
| `usage_counters`      | `feature_key`, `used int`                                                                                                                                              | e.g. editor and viewer seats in use.                                                                                                                   |
| `audit_log`           | `id bigint identity`, `actor_id`, `entity`, `entity_id`, `action` insert / update / delete / rename / merge / import / restore, `old jsonb`, `new jsonb`, `created_at` | **Insert-only**, written by triggers (security definer). Index `(space_id, entity, entity_id)`. Source of a receipt's change history (RCP-4).          |
| `templates`           | `space_id null` (null = system template), `key`, `name`, `description`, `version`                                                                                      | Owner templates (CAT-13) have `space_id` set.                                                                                                          |
| `template_categories` | `template_id`, `parent_id` (phase), `name`, `color`, `sort_order`, `cost_code`                                                                                         | Copied into `categories` when applied (CAT-12: copied, not linked).                                                                                    |
| `template_focus_tabs` | `template_id`, `name`, `sort_order`, `category_names text[]`, `breakdown`, `groups jsonb`, `pinned_vendor_name`                                                        | CL-11. Uses category **names**; `apply_template` resolves them to the space's ids. Release 1: only New home build has tabs.                            |
| `template_tiles`      | `template_id`, `label`, `kind` total / phase / category, `category_name`, `sort_order`                                                                                 | Default dashboard tiles per template (review C7).                                                                                                      |

### CostLine tables (the money layer)

| Table                     | Columns (beyond the conventions)                                                                                                                                                                                                                                                                                                                | Notes                                                                                                                                                                                                                                           |
| ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `project_groups`          | `name`, `color`, `sort_order`, `deleted_at`                                                                                                                                                                                                                                                                                                     | SPC-5.                                                                                                                                                                                                                                          |
| `projects`                | `name`, `address`, `start_date`, `end_date`, `status` planning / active / on_hold / completed / archived, `type` default `construction`, `group_id` → project_groups (null = ungrouped), `parent_id` → projects (null), `sort_order`, `deleted_at`                                                                                              | One group per project (CL-15). `parent_id` is kept for parts but **unused in Release 1** (CL-16); a check allows one level only. Completed / archived = read-only (SPC-11).                                                                     |
| `project_tags`            | pk `(project_id, lower(tag))`, `tag`                                                                                                                                                                                                                                                                                                            | Filter-only, never used for access (CL-15).                                                                                                                                                                                                     |
| `categories`              | `parent_id` → categories (null = **phase**), `name`, `color`, `sort_order`, `kind` expense / income (default `expense`), `stream` default `build`, `cost_code`, `default_work_type` (null / labor / material / labor_material), `archived_at`, `source_template_id`, `deleted_at`                                                               | Phases are top-level rows; categories sit one level under a phase (trigger check). `default_work_type` starts blank (CL-12). Hard delete only when unused (CAT-9).                                                                              |
| `category_aliases`        | `category_id`, `alias`                                                                                                                                                                                                                                                                                                                          | Old names kept on rename and merge (CAT-6). Unique `(space_id, lower(alias))`.                                                                                                                                                                  |
| `counterparties`          | `name`, `archived_at`, `merged_into_id`, `deleted_at`                                                                                                                                                                                                                                                                                           | Vendors.                                                                                                                                                                                                                                        |
| `counterparty_aliases`    | `counterparty_id`, `alias`, `match` exact / contains / starts_with / regex                                                                                                                                                                                                                                                                      | Release 1 import writes `exact` aliases (review C4); the pattern kinds are VEN-4 (Should).                                                                                                                                                      |
| `accounts`                | `name`, `holder`, `kind` card / check / bank / cash / loan / other, `archived_at`                                                                                                                                                                                                                                                               | Payment methods ("Paid by Construction Loan", "Paid at Closing" are accounts).                                                                                                                                                                  |
| `payers`                  | `name`, `archived_at`                                                                                                                                                                                                                                                                                                                           | "Paid by" people: **whose money paid** (CL-10).                                                                                                                                                                                                 |
| `transactions`            | `txn_date date`, `amount numeric(12,2) not null`, `title`, `counterparty_id`, `account_id`, `paid_by_id` → payers, `status` submitted / approved / duplicate / rejected (default approved), `notes`, `check_number`, `source` receipt / import, `external_id`, `submitted_at`, `reimbursed_at`, `client_updated_at`, `updated_by`, `deleted_at` | **One per receipt.** Negative amounts = refunds. `txn_date` may be null (data check). Unique `(space_id, source, external_id)` so re-imports don't duplicate (IMP-4). `deleted_at` = Trash (RCP-5).                                             |
| `allocations`             | `transaction_id`, `project_id not null`, `category_id`, `work_type` (null / labor / material / labor_material), `amount numeric(12,2)`, `sort_order`                                                                                                                                                                                            | One row for a normal receipt, several for a split (SPC-9). Sum of `amount` = `transactions.amount` (deferred constraint trigger, `security definer` so it sees every share, not only the visible ones). `category_id` may be null (data check). |
| `attachments`             | `transaction_id`, `storage_path`, `file_name`, `mime_type`, `size_bytes`, `sort_order`, `deleted_at`                                                                                                                                                                                                                                            | Path layout in §6.                                                                                                                                                                                                                              |
| `saved_views`             | `project_id` (null = every project), `name`, `sort_order`, `filters jsonb`, `breakdown` vendor / item / groups, `groups jsonb`, `pinned_counterparty_id`                                                                                                                                                                                        | Focus tabs. `groups` items are `{name, category_ids[]}` or `{name, title_contains}` (Construction Loan: Invoices vs Fees).                                                                                                                      |
| `saved_view_categories`   | pk `(view_id, category_id)`                                                                                                                                                                                                                                                                                                                     | The categories a focus tab covers; a join table so category merges move them with a foreign key.                                                                                                                                                |
| `project_dashboard_tiles` | `project_id`, `label`, `kind` total / phase / category, `category_id`, `sort_order`                                                                                                                                                                                                                                                             | Copied from `template_tiles`; editable (DSH-1).                                                                                                                                                                                                 |
| `tombstones`              | `id bigserial`, `table_name`, `row_id`, `project_id`, `deleted_at`                                                                                                                                                                                                                                                                              | Hard-deleted rows, so devices can remove them (§5).                                                                                                                                                                                             |

On the device only: `outbox`, `pending_files`, `sync_state` (§5).

### ER diagrams

Every table also has `space_id` and the convention columns; they're left out of the diagrams for readability.

```mermaid
erDiagram
  profiles ||--o{ space_members : "is"
  spaces ||--|{ space_members : has
  spaces ||--o{ space_invites : has
  spaces ||--o{ member_access : has
  spaces ||--o{ ownership_transfers : has
  spaces ||--o| subscriptions : has
  plans ||--o{ subscriptions : "chosen in"
  plans ||--o{ plan_features : includes
  features ||--o{ plan_features : "part of"
  spaces ||--o{ usage_counters : tracks
  spaces ||--o{ audit_log : records
  templates ||--o{ template_categories : has
  templates ||--o{ template_focus_tabs : has
  templates ||--o{ template_tiles : has

  spaces {
    uuid id PK
    text name
    uuid owner_id FK
    text currency
    text time_zone
  }
  space_members {
    uuid space_id PK
    uuid user_id PK
    text role
    text status
  }
  member_access {
    uuid id PK
    uuid user_id
    text scope
    uuid group_id FK
    uuid project_id FK
  }
  subscriptions {
    uuid id PK
    text plan_id FK
    text status
    timestamptz trial_ends_at
  }
```

```mermaid
erDiagram
  project_groups ||--o{ projects : groups
  projects ||--o{ projects : "parts (later)"
  projects ||--o{ project_tags : tagged
  projects ||--o{ allocations : "costs in"
  projects ||--o{ project_dashboard_tiles : shows
  categories ||--o{ categories : "phase of"
  categories ||--o{ category_aliases : "old names"
  categories ||--o{ allocations : classifies
  counterparties ||--o{ counterparty_aliases : "spellings"
  counterparties ||--o{ transactions : "paid to"
  accounts ||--o{ transactions : "paid with"
  payers ||--o{ transactions : "paid by"
  transactions ||--|{ allocations : "split into"
  transactions ||--o{ attachments : has
  saved_views ||--o{ saved_view_categories : covers
  categories ||--o{ saved_view_categories : "in tab"

  transactions {
    uuid id PK
    date txn_date
    numeric amount
    text title
    text status
    uuid counterparty_id FK
    uuid account_id FK
    uuid paid_by_id FK
    text check_number
    text external_id
  }
  allocations {
    uuid id PK
    uuid transaction_id FK
    uuid project_id FK
    uuid category_id FK
    text work_type
    numeric amount
  }
  categories {
    uuid id PK
    uuid parent_id FK
    text name
    text default_work_type
    timestamptz archived_at
  }
  projects {
    uuid id PK
    uuid group_id FK
    uuid parent_id FK
    text status
  }
  attachments {
    uuid id PK
    uuid transaction_id FK
    text storage_path
    text mime_type
  }
```

### Key database functions

| Function                                                                           | Kind                    | Purpose                                                                                                                                                    |
| ---------------------------------------------------------------------------------- | ----------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `set_updated_at()`                                                                 | trigger                 | `updated_at = now()`, `updated_by = auth.uid()`.                                                                                                           |
| `handle_new_user()`                                                                | trigger on `auth.users` | First sign-in: profile, space, owner membership, 14-day trial subscription (AUTH-3). The template is applied on the welcome screen.                        |
| `apply_template(space, template)`                                                  | RPC                     | Adds phases, categories, focus tabs and tiles; skips names that already exist (CAT-11).                                                                    |
| `save_receipt(payload jsonb)`                                                      | RPC, security invoker   | Upserts a transaction with its allocations and attachments in one go; idempotent (`on conflict (id)`); last edit wins (§5). Used online and by the outbox. |
| `delete_receipt(id)` / `restore_receipt(id)`                                       | RPC                     | Trash and restore (RCP-5).                                                                                                                                 |
| `merge_categories(keep, others[])`, `merge_counterparties(keep, others[])`         | RPC                     | Move allocations, focus tabs and aliases, archive the others (CAT-8, VEN-3).                                                                               |
| `accept_invite(token)`                                                             | RPC, security definer   | Checks the hash, expiry and the seat limit **with a row lock** (MEM-6c), creates the membership and access rows.                                           |
| `is_space_member`, `space_role`, `can_see_project`, `has_feature`, `feature_limit` | helpers                 | §3 and §4.                                                                                                                                                 |

## 3. Security (RLS)

### Helper functions

All are `language sql stable security definer set search_path = ''`, and policies call `auth.uid()` as `(select auth.uid())` so it's evaluated once per statement.

| Helper                        | Returns                                                                                                                                                               |
| ----------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `is_space_member(space_id)`   | The user is an **active** member of the space (any role).                                                                                                             |
| `space_role(space_id)`        | `'owner'`, `'editor'`, `'viewer'` or null.                                                                                                                            |
| `can_see_project(project_id)` | The user is the owner, or has `member_access` with scope `all`, or the project's `group_id` is one of their groups, or the project is one of their projects (CL-101). |
| `can_edit_space(space_id)`    | Role is owner or editor **and** the space is writable (`space_is_writable`: subscription not ended, ENT-3).                                                           |

### Policy pattern

| Table kind                                                                                           | select                                                                                                                                                               | insert / update / delete                                                                                                          |
| ---------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| Space-wide lookups (`categories`, `counterparties`, `accounts`, `payers`, aliases, `project_groups`) | `is_space_member(space_id)`                                                                                                                                          | Owner only, through `space_role(space_id) = 'owner'`; editors may **insert** counterparties (MEM-4c).                             |
| Project-scoped (`projects`, `project_tags`, `project_dashboard_tiles`)                               | `is_space_member(space_id) and can_see_project(id or project_id)`                                                                                                    | `can_edit_space(space_id) and can_see_project(...)`; creating projects is owner only.                                             |
| `allocations`                                                                                        | `is_space_member(space_id) and can_see_project(project_id)`                                                                                                          | `can_edit_space(space_id) and can_see_project(project_id)`, so editors can't move a share into a project they can't see (MEM-4d). |
| `transactions`, `attachments`                                                                        | member, and **at least one allocation of the transaction is visible** (`exists (select 1 from allocations a where a.transaction_id = …)`, which itself respects RLS) | `can_edit_space(space_id)` plus the same visibility rule.                                                                         |
| `saved_views`                                                                                        | member, and `project_id is null or can_see_project(project_id)`                                                                                                      | owner only (LST-4), plus `has_feature(space_id, 'build.focus_tabs')`.                                                             |
| Members, invites, access, transfers                                                                  | owner sees all rows of the space; a member sees their own row                                                                                                        | owner only (MEM-8); acceptance goes through `security definer` RPCs.                                                              |
| `subscriptions`, `usage_counters`                                                                    | every active member of the space (the app needs the entitlements for every member, ENT-2)                                                                            | none through the API (first-sign-in trigger, RPCs, billing webhooks with the secret key).                                         |
| `profiles`                                                                                           | own row, plus display names of people who share a space                                                                                                              | own row only.                                                                                                                     |
| `spaces`                                                                                             | `is_space_member(id)`                                                                                                                                                | update owner only; insert via the first-sign-in trigger; delete via the admin job.                                                |
| `audit_log`                                                                                          | owner of the space (filtered to visible projects for members if ever shown)                                                                                          | none (triggers only).                                                                                                             |
| Global (`plans`, `features`, `plan_features`, system templates)                                      | every signed-in user                                                                                                                                                 | none (migrations only).                                                                                                           |

**Split receipts (MEM-4b).** A member who can see one share sees the transaction (title, vendor, date, total and the attachment, because it's the same document) and **only the allocations of projects they can see**. The app shows the rest as "Other project" with no name or amount. The total is visible by design: it's printed on the receipt itself. An editor can change only the shares they can see; `save_receipt` leaves hidden shares untouched and refuses to change the total of a receipt that has hidden shares (the owner can).

**Storage.** Bucket `attachments` is private (`public = false`, 20 MB, JPEG/PNG/HEIC/WebP/PDF). The path is `<space_id>/<transaction_id>/<attachment_id>-<file name>`:

- read: `is_space_member(folder 1)` **and** the transaction in folder 2 is visible (`exists (select 1 from public.transactions t where t.id = folder 2)`, which respects RLS);
- upload / update / delete: `can_edit_space(folder 1)` and the same transaction check (a brand-new transaction is saved before its files, see §6).

**Composite foreign keys** stop cross-space references even if a policy has a bug. **Automated tests** (pgTAP in `supabase/tests/`, CL-83 and CL-108): a second user reads 0 rows from every table and every storage folder of another space; a viewer can't write; a member limited to project A gets 0 rows and 0 totals from project B, including the hidden share of a split receipt; a removed member loses access at once.

## 4. Entitlements

- `space_entitlements` (view) resolves the space's **current subscription** → plan → `plan_features`. A subscription counts while `status in ('trialing','active','past_due')` and its trial or period hasn't ended.
- `has_feature(space_id, key) → boolean` and `feature_limit(space_id, key) → int` (null = unlimited) read that view. Release 1 keys: `build.receipts`, `build.dashboard`, `build.focus_tabs`, `build.import`, `build.export`, `build.data_checks`, `build.members` (limit), `build.viewers` (limit). Pro keys are seeded but off.

**Where it's checked (ENT-1):**

| Layer    | How                                                                                                                                                                                                                               |
| -------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Database | Write policies on feature tables add `has_feature(space_id, '<key>')` (e.g. `saved_views` needs `build.focus_tabs`). `accept_invite` and invite creation compare `usage_counters` with `feature_limit` under a row lock (MEM-6c). |
| Server   | Server Actions and route handlers check `has_feature` first and return a "locked" result instead of an error.                                                                                                                     |
| UI       | Screens read the space's entitlements once (cached with the session) and show a lock with an upgrade note (ENT-2).                                                                                                                |

**Subscription ended (ENT-3):** `can_edit_space` returns false, so every write policy fails, while reads and export keep working. Nothing is deleted. Members over the limit are **suspended** (`space_members.status`), never removed (MEM-6b, MEM-6d).

## 5. Offline and sync

Decision: **Dexie 4 + CostLine's own sync code** ([ADR 0006](adr/0006-offline-sync-dexie.md)).

### What's on the device

| Dexie table     | Contents                                                                                                                                                                                                                                            |
| --------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Lookups         | `projects`, `project_groups`, `categories`, `category_aliases`, `counterparties`, `counterparty_aliases`, `accounts`, `payers`, `saved_views`, `saved_view_categories`, `project_dashboard_tiles`: everything the user can see in the current space |
| Receipts        | `transactions`, `allocations`, `attachments` (metadata only) of the **current project, last 24 months** (MOB-4)                                                                                                                                     |
| `outbox`        | Writes made on the device, in order: `{id, op, payload, created_at, attempts, last_error}`                                                                                                                                                          |
| `pending_files` | Photo and PDF blobs waiting to upload (MOB-5)                                                                                                                                                                                                       |
| `sync_state`    | Per table: last pulled `updated_at` cursor; last full id check                                                                                                                                                                                      |

The service worker (Serwist) caches the app itself so it opens with no connection (MOB-3). The dashboard and lists read from Dexie when offline.

### Pull (server → device)

1. For each table: `select * … where updated_at > cursor - 2 minutes order by updated_at, id`, in pages. The 2-minute overlap catches rows from transactions that committed late; writes are idempotent, so re-reading a row is harmless.
2. Rows with `deleted_at` set are removed locally; `tombstones` since the cursor remove hard-deleted rows.
3. **RLS decides what reaches the phone.** There is no second copy of the access rules.
4. **Lost access (MEM-4f, MEM-5):** a row the user can no longer see isn't returned at all, not even as deleted. So on app open (and at least daily) the device fetches the id lists of each table and deletes local rows that aren't in them. Switching space or signing out clears Dexie for that space (AUTH-5 warns first if the outbox isn't empty).

### Push (device → server)

1. Every change on the device writes the local row **and** an outbox entry in one Dexie transaction, so the UI updates at once and shows "waiting to sync".
2. IDs are created on the device with `crypto.randomUUID()` (MOB-6), so a new receipt, its allocations and its files can reference each other before they reach the server.
3. The outbox runs **in order**, one entry at a time: upload pending files first (§6), then call the RPC (`save_receipt`, `delete_receipt`, create vendor, …). RPCs upsert with `on conflict (id)`, so a retry after a dropped connection never duplicates.
4. **Last edit wins (MOB-7):** each edit carries `client_updated_at` (the device's time of the edit). `save_receipt` applies it only if it's newer than the stored `client_updated_at`; an older edit is skipped and recorded in `audit_log`. Every applied change is logged.
5. Network errors retry with back-off. A rejected write (RLS denied, validation failed) stays in the outbox marked failed and appears in the sync sheet (screen 10) for the user to fix or discard.
6. Sync runs on reconnect, on app open and after each local change (debounced), so a receipt made offline reaches Supabase within seconds of reconnecting (acceptance test 4: within 30 s).

**iOS Safari** can evict website storage when the PWA isn't used for a while. The device copy is a cache: anything not in the outbox can be pulled again. The app asks for persistent storage (`navigator.storage.persist()`) and warns when the outbox is old.

## 6. Files

**Upload (new or edited receipt):**

1. The user takes a photo or picks files (FILE-1, FILE-2). Accepted: JPEG, PNG, HEIC, WebP, PDF, up to 20 MB each.
2. **On the device:** photos are resized to a long edge of at most 2,400 px and saved as JPEG (MOB-8). **HEIC is converted to JPEG here** (FILE-3): Safari can decode HEIC natively; other browsers use a small WASM decoder, loaded only when a HEIC file appears (e.g. during import). PDFs are kept as they are.
3. The file goes into `pending_files` and the outbox. When online, it's uploaded to `attachments/<space_id>/<transaction_id>/<attachment_id>-<file name>` with the user's session (storage policies apply). Files over 6 MB use resumable uploads.
4. `save_receipt` then saves the `attachments` rows. For a brand-new receipt the outbox saves the transaction first, then uploads, then saves the attachment rows, so the storage policy's "transaction is visible" check passes.
5. Files uploaded but never linked (app closed mid-save) are removed by the daily cleanup after 24 hours.

**Viewing (FILE-4, FILE-5):** the app asks Storage for **signed URLs** that expire after 10 minutes (`createSignedUrls` for all files of a receipt in one call). Files are never public. Images open with tap to zoom; PDFs inline.

**Deleting:** removing a file soft-deletes its row; the daily cleanup deletes the stored object later. Trash purge, account deletion and space deletion remove the whole `<space_id>/…` folder through the Storage API with the secret key. Deleting `storage.objects` rows with SQL is not enough because it leaves the stored files behind.

**Daily cleanup** (Vercel Cron → route handler protected by a cron secret, using the secret key): purge receipts trashed more than 30 days ago (rows, files, tombstones), remove orphaned files, expire invites and ownership transfers.

## 7. Totals

Totals are computed **in the database** (§7 Performance and Money) by views created `with (security_invoker = true)`, so RLS applies to them as if the user queried the tables. A member's totals therefore only include the projects they can see (MEM-4a).

| View                | Columns                                                                                                                                                                                | Used by                                           |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------- |
| `receipt_lines`     | one row per allocation with its transaction's date, vendor, account, payer, status, phase (the category's parent) and a `counted` flag (status not duplicate or rejected, not deleted) | the base for everything below; list and export    |
| `spend_by_category` | project, phase, category, total, receipt count                                                                                                                                         | spend by phase with expand (DSH-2), tiles (DSH-1) |
| `spend_by_vendor`   | project, vendor, total, count                                                                                                                                                          | top vendors (DSH-3)                               |
| `spend_by_month`    | project, month, phase, total                                                                                                                                                           | build timeline (DSH-4), cumulative line (DSH-7)   |
| `receipt_checks`    | transaction id, check kind (duplicate, submitted, no date, date out of range, no category, no attachment)                                                                              | data checks (CHK-1)                               |

- **Duplicates and Rejected are left out of every total** (RCP-3, review C1 and U4).
- **Filters and search (DSH-6):** the dashboard calls SQL functions with the same logic as the views plus filter arguments (`dashboard_totals(project_id, filters jsonb)`), returning all chart data in one round trip.
- **Indexes:** `allocations (space_id, project_id, category_id)`, `transactions (space_id, txn_date)`, `transactions (space_id, counterparty_id)`. Target: dashboard < 2 s on 4G with 2,000 receipts, checked with a seeded test space.
- **Offline:** the dashboard is computed on the device from Dexie with one TypeScript implementation of the same rules. A test compares its results with the database views on the same sample data, so the two can't drift.

## 8. Open risks

| Risk                                      | Why it matters                                                                                | Plan                                                                                                                                                      |
| ----------------------------------------- | --------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| RLS performance with project access       | `can_see_project` and the "any visible allocation" check run per row                          | `stable` helpers, indexed lookups, `(select auth.uid())`; measure with 2,000 receipts in CL-108; fall back to a per-statement list of visible project ids |
| Pull cursor misses rows                   | `updated_at` is set when a transaction starts, so a slow transaction can commit "in the past" | 2-minute overlap on every pull; daily full id check                                                                                                       |
| Last edit wins by device time             | A device with a wrong clock could win or lose wrongly                                         | Small team, low risk; every change is in `audit_log`, so a lost edit can be found and restored                                                            |
| iOS storage eviction                      | Unsynced photos could be lost if the PWA isn't opened for weeks                               | Persistent storage request; outbox age warning; sync on every app open                                                                                    |
| Offline totals drift from database totals | Two implementations of the same rules                                                         | Shared test fixture comparing both (§7)                                                                                                                   |
| HEIC conversion in non-Safari browsers    | WASM decoder is large and slow on big files                                                   | Load only when needed; only 3 HEIC files in the Gents Home data                                                                                           |
| Split receipts and visibility             | MEM-4b is easy to get subtly wrong (hidden shares leaking through totals or joins)            | Dedicated pgTAP tests in CL-108 (acceptance test 5)                                                                                                       |
| Vercel Hobby limits                       | Cron runs once a day; 100 deployments a day                                                   | Enough for Release 1; move to Pro before any paid launch (CL-235)                                                                                         |
| Requirements still at v0.1 + decisions    | This doc follows the decisions up to 2026-12-05                                               | Re-check this doc when CL-18 freezes v1.0                                                                                                                 |

## Choices made in this doc

Small choices the cards and decisions didn't settle. Each is easy to change before Sprint 02 builds it; the owner should confirm or adjust them.

1. **Multi-table writes go through Postgres RPC functions** (`save_receipt` and friends), used by both Server Actions and the offline outbox.
2. **New receipts default to status Approved** (540 of 543 imported receipts are Approved); Submitted stays available.
3. **HEIC is converted to JPEG on the device before upload, and only the JPEG is kept.** The original HEIC is not stored.
4. **Last edit wins by the device's edit time** (`client_updated_at`), not by arrival order at the server.
5. **Hard deletes write tombstones**; everything else soft-deletes.
6. **Focus tab categories use a join table** (`saved_view_categories`) instead of an id array, so merges keep them correct.
7. **Daily cleanup runs on Vercel Cron** with the secret key (trash purge, orphaned files, expiries).
8. **Signed URLs expire after 10 minutes.**
9. **The offline dashboard computes totals in TypeScript**, tested against the database views.
10. **`spaces.catch_all_category_id`** stores the space's catch-all phase (CAT-4), set to "Misc & running costs" by the template.

## Release 2 groundwork

Contracts, bills and partial payments (§5.14) are **not** designed here. `transactions` is ready for them (CL-130):

- `payment_applications(transaction_id, bill_id or contract_item_id, amount)` will reference `transactions(space_id, id)` with a composite key; no existing row changes.
- `transactions` has `check_number` and **no "paid" status**; paid amounts are always computed from applications.
- Allocations stay separate from transactions, so contracts can be split across projects the same way (CON-5).

## Checked against the requirements

| Requirement                                                                                         | Where                                                                                                               |
| --------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------- |
| §7 Security: RLS by `space_id`, composite FKs, secret key server-only, signed URLs, isolation tests | §1 rules, §2 conventions, §3, §6                                                                                    |
| §7 Privacy: export and account deletion                                                             | §6 (deletion job); export reads the same views (EXP, Sprint 15)                                                     |
| §7 Performance: dashboard < 2 s, charts in database views                                           | §7                                                                                                                  |
| §7 Reliability: daily backups, point-in-time restore                                                | Supabase plan setting (owner, before launch); files rely on Supabase Storage redundancy                             |
| §7 Accessibility                                                                                    | UI work (chart table toggle DSH-5); no data-model impact                                                            |
| §7 Audit: receipts, categories, vendors, imports                                                    | `audit_log` triggers (§2)                                                                                           |
| §7 Money: `numeric(12,2)`, totals in the database, one currency per space                           | §2 conventions, §7                                                                                                  |
| §8 Platform tables (profiles … template_categories)                                                 | §2 platform tables, plus `template_focus_tabs`, `template_tiles` (CL-11, review C7)                                 |
| §8 CostLine tables (projects … saved_views)                                                         | §2 CostLine tables, plus `payers` (CL-10), `saved_view_categories`, `project_dashboard_tiles`, `tombstones` (CL-22) |
| §8 `outbox` on the device only                                                                      | §5                                                                                                                  |
| §8 Every table has `space_id`, timestamps, `created_by`; `deleted_at` where deletable               | §2 conventions (exceptions listed)                                                                                  |
