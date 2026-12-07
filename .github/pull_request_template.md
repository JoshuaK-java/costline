## Card

Closes https://costline.youtrack.cloud/issue/CL-

## What changed

-

## Checklist

- [ ] PR title starts with CL-xx
- [ ] Tests added/updated and passing locally (`npm test`)
- [ ] Lint, type-check, format and build pass (`npm run lint`, `npm run typecheck`, `npm run format:check`, `npm run build`)
- [ ] Database change? Migration added in `supabase/migrations/`
- [ ] New/changed table? RLS policy added + RLS test updated
- [ ] New table with `space_id`? Added to `supabase/tests/database/10_rls_isolation.test.sql` (read, write and coverage lists)
- [ ] No secrets in code (only in .env.local / Vercel / vault)
- [ ] UI change? Screenshots (desktop + phone) below
- [ ] Docs updated (README / KB / ADR) if needed

## Screenshots
