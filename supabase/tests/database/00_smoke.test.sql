-- Smoke test: proves the database tests pipeline works (CL-68).
-- Real RLS tests (user A can never read user B's rows) are added in CL-83.
begin;
select plan(1);
select ok(true, 'database is reachable');
select * from finish();
rollback;
