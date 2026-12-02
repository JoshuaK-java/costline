# 0002 – Stack: Next.js, Supabase and Vercel

Date: 2026-11-20 (recorded 2026-12-01) · Status: Accepted · Card: CL-79 (Requirements §10)

## Context

CostLine replaces a single HTML page that reads an Excel export. It must run as a website and as an installable iPhone app (PWA) with offline capture, sign in with Google and Apple, keep each owner's data private, and store receipt photos. One developer builds it.

## Decision

- **Next.js (App Router) + TypeScript (strict) + Tailwind CSS** for the app.
- **Supabase** for the backend: Postgres, Auth (Google + Apple), Storage and Row-Level Security.
- **Vercel** for hosting: production from `main`, a preview deployment for every PR.
- **Serwist** for the PWA; Capacitor (App Store) in Release 2.

## Options considered

The requirements (v0.1, §10) fixed the stack without writing down the alternatives. The reasons below are why it fits.

## Consequences

- Supabase covers the database, sign-in, file storage and per-user access rules in one service. Data isolation is enforced in the database (RLS), not only in app code.
- Next.js and Vercel come from the same company, so deploys and preview URLs need almost no setup.
- One language (TypeScript) across the frontend and server code.
- Tied to Supabase's and Vercel's plans and limits (Vercel Hobby is non-commercial: move to Pro before a paid launch, CL-235).
