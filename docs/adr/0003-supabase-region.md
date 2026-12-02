# 0003 – Supabase region: us-east-1

Date: 2026-11-25 · Status: Accepted · Card: CL-43

## Context

A Supabase project's region can't be changed after it's created; moving means a new project and a data migration. The card planned `us-west-1` (near the users in California).

## Decision

Both `costline-dev` and `costline-prod` are in **`us-east-1` (East US, North Virginia)**.

## Options considered

- `us-west-1`: closest to the users' browsers, but far from Vercel's default server region.
- `us-east-1` (chosen): next to Vercel's default server region `iad1` (Washington DC).

## Consequences

Server code (Server Components, route handlers) talks to the database many times per page, and it now does so with almost no delay. The extra delay between a browser in California and the server is small and paid once per request. Revisit only if Vercel's server region moves away from East US.
