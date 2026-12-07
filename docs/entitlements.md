# Entitlements

What each space may do depends on its **plan**. Plans and feature keys are **data** (migrations), so changing what a plan includes needs no code change (ENT-4). Design: [`design.md`](design.md) §4.

## Plans

| Plan             | Status in Release 1 | Price                         |
| ---------------- | ------------------- | ----------------------------- |
| `trial`          | active (14 days)    | none                          |
| `build_core`     | active              | none yet ("Free during beta") |
| `build_pro`      | seeded, inactive    | none yet                      |
| `build_business` | seeded, inactive    | none yet                      |

Prices are `null` until billing is built (CL-13, Release 2); setting them is a new migration.

## Plan × feature

`limit_value` null = flag on / unlimited. Seeded by `supabase/migrations/…_seed_plans_features.sql` (CL-96).

| Feature key         | Kind  | trial | build_core | build_pro | build_business |
| ------------------- | ----- | ----- | ---------- | --------- | -------------- |
| `build.receipts`    | flag  | ✓     | ✓          | ✓         | ✓              |
| `build.dashboard`   | flag  | ✓     | ✓          | ✓         | ✓              |
| `build.focus_tabs`  | flag  | ✓     | ✓          | ✓         | ✓              |
| `build.import`      | flag  | ✓     | ✓          | ✓         | ✓              |
| `build.export`      | flag  | ✓     | ✓          | ✓         | ✓              |
| `build.data_checks` | flag  | ✓     | ✓          | ✓         | ✓              |
| `build.members`     | limit | 3     | 0          | 3         | 10             |
| `build.viewers`     | limit | 5     | 0          | 5         | 5              |

`build.members` counts **Editor** seats; the owner isn't counted.

**Reserved for Release 2** (keys exist, no plan includes them): `build.ai_scan`, `build.budgets`, `build.loan_draws`, `build.reimbursements`, `build.contracts`, `build.bills`.

## How a space gets its features

`space_entitlements` (view) resolves each space's **current subscription** → plan → `plan_features`. A subscription counts while it is `trialing` / `active` / `past_due` and its trial or period hasn't ended. A new user's space starts on `trial` (first-sign-in trigger, CL-88).

## Changing a plan

Write a **new** migration with `insert … on conflict … do update` (never edit an applied one), update the table above, and run `npx supabase db reset` + `npx supabase test db` (`07_plans_features.test.sql` checks the table).
