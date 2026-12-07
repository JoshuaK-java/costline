-- CL-81 Plans, features, subscriptions, entitlements, usage, audit log, templates.
-- Made-up sample data only. Runs in a transaction and is rolled back.
begin;
select plan(32);

-- Tables exist, with RLS enabled -------------------------------------------------
select has_table('public', t, format('%s exists', t))
from unnest(array[
  'audit_log', 'features', 'plan_features', 'plans', 'subscriptions',
  'template_categories', 'templates', 'usage_counters'
]) as t
order by t;

select ok(relrowsecurity, format('RLS enabled on %s', relname))
from pg_class
where oid in (
  'public.audit_log'::regclass,
  'public.features'::regclass,
  'public.plan_features'::regclass,
  'public.plans'::regclass,
  'public.subscriptions'::regclass,
  'public.template_categories'::regclass,
  'public.templates'::regclass,
  'public.usage_counters'::regclass
)
order by relname;

select has_view('public', 'space_entitlements', 'space_entitlements view exists');

-- features.kind check (as the table owner) ------------------------------------------
select throws_ok(
  $$ insert into public.features (key, kind) values ('test.bad_kind', 'toggle') $$,
  '23514', null, 'features refuses a kind other than flag/limit'
);

-- Sample data (as the table owner, like a migration) ---------------------------------
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'alice@example.test');
insert into public.profiles (id, display_name) values ('00000000-0000-0000-0000-0000000000a1', 'Alice Sample')
on conflict (id) do update set display_name = excluded.display_name;
-- Since CL-88, a new auth user also gets their own "My space" (first-sign-in trigger). These
-- tests build their own spaces, so remove the automatic ones.
delete from public.spaces where name = 'My space';
insert into public.spaces (id, name, owner_id) values
  ('00000000-0000-0000-0000-00000000aaaa', 'Sample space', '00000000-0000-0000-0000-0000000000a1');
insert into public.plans (id, name, price_monthly) values ('test_plan', 'Test plan', 0);
insert into public.features (key, kind) values ('test.flag', 'flag'), ('test.seats', 'limit');
insert into public.plan_features (plan_id, feature_key, limit_value) values
  ('test_plan', 'test.flag', null), ('test_plan', 'test.seats', 3);
insert into public.subscriptions (space_id, plan_id, status, trial_ends_at) values
  ('00000000-0000-0000-0000-00000000aaaa', 'test_plan', 'trialing', now() + interval '14 days');
insert into public.templates (id, key, name) values
  ('00000000-0000-0000-0000-0000000000f1', 'test_system', 'System sample');
insert into public.template_categories (id, template_id, name) values
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000f1', 'Sample phase');
insert into public.templates (id, space_id, name) values
  ('00000000-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-00000000aaaa', 'Owner sample');
insert into public.audit_log (space_id, actor_id, entity, entity_id, action, new) values
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000a1', 'spaces',
   '00000000-0000-0000-0000-00000000aaaa', 'insert', '{"name": "Sample space"}');

-- Entitlements view resolves the current subscription ---------------------------------
select results_eq(
  $$ select feature_key, limit_value from public.space_entitlements
     where space_id = '00000000-0000-0000-0000-00000000aaaa' order by feature_key $$,
  $$ values ('test.flag'::text, null::int), ('test.seats'::text, 3) $$,
  'space_entitlements lists the trial plan''s features'
);
select throws_ok(
  $$ insert into public.subscriptions (space_id, plan_id, status, trial_ends_at) values
     ('00000000-0000-0000-0000-00000000aaaa', 'test_plan', 'active', null) $$,
  '23505', null, 'a space has at most one current subscription'
);

-- audit_log is insert-only even for the table owner -------------------------------------
select throws_ok(
  $$ update public.audit_log set action = 'delete' $$,
  '42501', null, 'audit_log rows cannot be updated'
);

-- Signed in as a regular user -------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a1", "role": "authenticated"}';

select isnt_empty($$ select 1 from public.plans where id = 'test_plan' $$, 'signed-in user can read plans');
select isnt_empty($$ select 1 from public.features where key = 'test.flag' $$, 'signed-in user can read features');
select isnt_empty(
  $$ select 1 from public.plan_features where plan_id = 'test_plan' $$, 'signed-in user can read plan_features'
);
select results_eq(
  $$ select name from public.templates order by name $$,
  $$ values ('System sample'::text) $$,
  'signed-in user reads system templates only (owner templates wait for CL-82)'
);
select isnt_empty(
  $$ select 1 from public.template_categories where template_id = '00000000-0000-0000-0000-0000000000f1' $$,
  'signed-in user can read system template categories'
);

select throws_ok(
  $$ insert into public.plans (id, name) values ('hacked', 'Hacked') $$,
  '42501', null, 'signed-in user cannot insert plans'
);
select throws_ok(
  $$ update public.features set description = 'x' $$,
  '42501', null, 'signed-in user cannot update features'
);
select throws_ok(
  $$ delete from public.plan_features $$,
  '42501', null, 'signed-in user cannot delete plan_features'
);
-- Since CL-82 signed-in users may update their own space's templates, so RLS filters system
-- templates out of the update (0 rows) instead of refusing the whole statement.
select is_empty(
  $$ update public.templates set name = 'x' where space_id is null returning id $$,
  'signed-in user cannot update system templates'
);
select throws_ok(
  $$ update public.audit_log set action = 'delete' $$,
  '42501', null, 'signed-in user cannot update audit_log'
);
select throws_ok(
  $$ delete from public.audit_log $$,
  '42501', null, 'signed-in user cannot delete audit_log'
);

reset role;

select * from finish();
rollback;
