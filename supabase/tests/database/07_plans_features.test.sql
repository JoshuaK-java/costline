-- CL-96 ENT-4: seeded plans, feature keys and plan_features. Rolled back.
begin;
select plan(8);

select results_eq(
  $$ select id, active, price_monthly is null and price_yearly is null from public.plans order by id $$,
  $$ values ('build_business'::text, false, true), ('build_core'::text, true, true),
            ('build_pro'::text, false, true), ('trial'::text, true, true) $$,
  'plans: trial and build_core active, pro and business seeded but inactive, no prices yet'
);

select is(
  (select count(*)::int from public.features where key like 'build.%'), 14,
  '8 Release 1 feature keys + 6 reserved Release 2 keys'
);

select results_eq(
  $$ select key from public.features where kind = 'limit' order by key $$,
  $$ values ('build.members'::text), ('build.viewers'::text) $$,
  'build.members and build.viewers are limits; everything else is a flag'
);

-- Every plan has all six Release 1 flags, switched on.
select is_empty(
  $$ select p.id, f.key
     from public.plans p
     cross join unnest(array['build.receipts', 'build.dashboard', 'build.focus_tabs',
                             'build.import', 'build.export', 'build.data_checks']) as f (key)
     where not exists (select 1 from public.plan_features pf
                       where pf.plan_id = p.id and pf.feature_key = f.key and pf.limit_value is null) $$,
  'every plan includes every Release 1 flag'
);

select results_eq(
  $$ select feature_key, limit_value from public.plan_features
     where plan_id = 'trial' and feature_key in ('build.members', 'build.viewers') order by 1 $$,
  $$ values ('build.members'::text, 3), ('build.viewers'::text, 5) $$,
  'trial: 3 editor seats, 5 viewers'
);
select results_eq(
  $$ select feature_key, limit_value from public.plan_features
     where plan_id = 'build_core' and feature_key in ('build.members', 'build.viewers') order by 1 $$,
  $$ values ('build.members'::text, 0), ('build.viewers'::text, 0) $$,
  'build_core: 0 editor seats, 0 viewers'
);

select is_empty(
  $$ select 1 from public.plan_features
     where feature_key in ('build.ai_scan', 'build.budgets', 'build.loan_draws',
                           'build.reimbursements', 'build.contracts', 'build.bills') $$,
  'no plan includes a reserved Release 2 key'
);

-- The trial a new user gets resolves to these features.
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000c9', 'trial-user@example.test');
select results_eq(
  $$ select e.feature_key, e.limit_value from public.space_entitlements e
     join public.spaces s on s.id = e.space_id
     where s.owner_id = '00000000-0000-0000-0000-0000000000c9' and e.feature_kind = 'limit'
     order by 1 $$,
  $$ values ('build.members'::text, 3), ('build.viewers'::text, 5) $$,
  'a new user''s space gets the trial limits through space_entitlements'
);

-- Re-running the migration is checked by hand (the test container can't see the migration files):
-- see the CL-96 PR. Every insert is `on conflict … do update`.

select * from finish();
rollback;
