# 0004 – Supabase publishable and secret keys

Date: 2026-11-25 · Status: Accepted · Cards: CL-43, CL-57, CL-61

## Context

Supabase has two kinds of API keys. The legacy `anon` and `service_role` JWT keys are being deprecated by the end of 2026. They're replaced by **publishable** (`sb_publishable_…`) and **secret** (`sb_secret_…`) keys, which can be rotated one at a time without breaking every client.

## Decision

Use only the new keys:

- `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` (replaces `anon`): safe in the browser; Row-Level Security decides what it can read.
- `SUPABASE_SECRET_KEY` (replaces `service_role`): **server only**, never `NEXT_PUBLIC_`, never committed. `lib/env.ts` checks it starts with `sb_secret_`.

## Options considered

- Legacy `anon` / `service_role`: most tutorials still show them, but they're going away.
- New publishable / secret keys (chosen): no migration later, and per-key rotation.

## Consequences

Code and docs that show the legacy key names need translating. The secret key bypasses RLS, so it's only used in server code through the admin client, and gitleaks has a custom `sb_secret_` rule to stop it being committed (ADR 0005).
