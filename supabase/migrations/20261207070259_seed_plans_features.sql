-- CL-96 ENT-4: plans, feature keys and what each plan includes.
-- Reference data for every environment (local, dev, prod), so it's a migration, not seed.sql.
-- Re-runnable: every insert is `on conflict … do update`. Change a plan later with a NEW migration.
-- Prices stay null in Release 1 ("Free during beta"; CL-13 deferred to Release 2).

-- ---------------------------------------------------------------------------
-- Plans
-- ---------------------------------------------------------------------------
insert into public.plans (id, name, price_monthly, price_yearly, active) values
  ('trial',          'Trial',          null, null, true),
  ('build_core',     'Build Core',     null, null, true),
  -- Not sold in Release 1; seeded so their feature rows can be reviewed now.
  ('build_pro',      'Build Pro',      null, null, false),
  ('build_business', 'Build Business', null, null, false)
on conflict (id) do update
  set name = excluded.name,
      active = excluded.active;

-- ---------------------------------------------------------------------------
-- Feature keys
-- ---------------------------------------------------------------------------
insert into public.features (key, kind, description) values
  -- Release 1 flags
  ('build.receipts',       'flag',  'Add, edit and delete receipts'),
  ('build.dashboard',      'flag',  'Project dashboard and charts'),
  ('build.focus_tabs',     'flag',  'Saved focus tabs (saved views)'),
  ('build.import',         'flag',  'Import receipts from a spreadsheet'),
  ('build.export',         'flag',  'Export receipts and attachments'),
  ('build.data_checks',    'flag',  'Data checks (duplicates, missing dates, ...)'),
  -- Release 1 limits
  ('build.members',        'limit', 'Editor seats (the owner is not counted)'),
  ('build.viewers',        'limit', 'Viewer seats'),
  -- Reserved for Release 2: no plan includes them yet
  ('build.ai_scan',        'flag',  'Release 2: read receipts with AI'),
  ('build.budgets',        'flag',  'Release 2: budgets'),
  ('build.loan_draws',     'flag',  'Release 2: construction loan draws'),
  ('build.reimbursements', 'flag',  'Release 2: reimbursements'),
  ('build.contracts',      'flag',  'Release 2: contracts'),
  ('build.bills',          'flag',  'Release 2: bills and partial payments')
on conflict (key) do update
  set kind = excluded.kind,
      description = excluded.description;

-- ---------------------------------------------------------------------------
-- Plan x feature. limit_value null = flag on / unlimited.
--
-- | Key                 | trial | build_core | build_pro | build_business |
-- | all Release 1 flags |  on   |     on     |    on     |       on       |
-- | build.members       |   3   |     0      |    3      |       10       |
-- | build.viewers       |   5   |     0      |    5      |       5        |
-- ---------------------------------------------------------------------------
insert into public.plan_features (plan_id, feature_key, limit_value)
select p.plan_id, f.key, null
from (values ('trial'), ('build_core'), ('build_pro'), ('build_business')) as p (plan_id)
cross join (values
  ('build.receipts'), ('build.dashboard'), ('build.focus_tabs'),
  ('build.import'), ('build.export'), ('build.data_checks')
) as f (key)
union all
select plan_id, feature_key, limit_value
from (values
  ('trial',          'build.members', 3),
  ('trial',          'build.viewers', 5),
  ('build_core',     'build.members', 0),
  ('build_core',     'build.viewers', 0),
  ('build_pro',      'build.members', 3),
  ('build_pro',      'build.viewers', 5),
  ('build_business', 'build.members', 10),
  ('build_business', 'build.viewers', 5)
) as l (plan_id, feature_key, limit_value)
on conflict (plan_id, feature_key) do update
  set limit_value = excluded.limit_value;
