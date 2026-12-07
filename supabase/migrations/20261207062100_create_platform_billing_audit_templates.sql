-- CL-81 Platform tables: plans, features, subscriptions, entitlements, usage, audit log, templates.
-- Follows docs/design.md §2 (platform tables) and §4 (entitlements).
--
-- RLS is enabled on every table. This migration adds only the READ policies for the
-- global, read-only reference tables (plans, features, plan_features, system templates),
-- so every signed-in user can read them. Space-owned tables (subscriptions, usage_counters,
-- audit_log, owner templates) get their policies in CL-82. Nothing here is writable
-- through the API: writes come from migrations, seed data, triggers and security definer
-- functions only.

-- ---------------------------------------------------------------------------
-- plans: global. Prices 0/null in Release 1 ("Free during beta").
-- ---------------------------------------------------------------------------
create table public.plans (
  id text primary key check (id ~ '^[a-z][a-z0-9_]*$'),
  name text not null,
  price_monthly numeric(12,2) check (price_monthly >= 0),
  price_yearly numeric(12,2) check (price_yearly >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

comment on table public.plans is 'Global plan list (trial, build_core, ...). Changed only by migrations.';

-- ---------------------------------------------------------------------------
-- features: global feature keys (build.receipts, build.members, ...).
-- ---------------------------------------------------------------------------
create table public.features (
  key text primary key check (key ~ '^[a-z]+\.[a-z0-9_]+$'),
  description text,
  kind text not null check (kind in ('flag', 'limit')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

comment on table public.features is 'Global feature keys. kind = flag (on/off) or limit (a number). Changed only by migrations.';

-- ---------------------------------------------------------------------------
-- plan_features: which features a plan includes. limit_value null = flag on / unlimited.
-- ---------------------------------------------------------------------------
create table public.plan_features (
  plan_id text not null references public.plans (id) on delete cascade,
  feature_key text not null references public.features (key) on delete cascade,
  limit_value int check (limit_value >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (plan_id, feature_key)
);

comment on table public.plan_features is 'Plan x feature. limit_value null = flag on / unlimited.';

create index plan_features_feature_key_idx on public.plan_features (feature_key);

-- ---------------------------------------------------------------------------
-- subscriptions: a space's plan. One current row per space.
-- ---------------------------------------------------------------------------
create table public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  space_id uuid not null references public.spaces (id) on delete cascade,
  plan_id text not null references public.plans (id),
  status text not null check (status in ('trialing', 'active', 'past_due', 'canceled', 'expired')),
  trial_ends_at timestamptz,
  current_period_end timestamptz,
  provider text not null default 'none' check (provider in ('none', 'stripe', 'app_store')),
  provider_ref text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  unique (space_id, id),
  constraint subscriptions_trial_end_check check (status <> 'trialing' or trial_ends_at is not null)
);

comment on table public.subscriptions is 'A space''s subscription. At most one current (trialing/active/past_due) row per space.';

-- At most one current subscription per space.
create unique index subscriptions_one_current_idx on public.subscriptions (space_id)
  where status in ('trialing', 'active', 'past_due');
create index subscriptions_plan_id_idx on public.subscriptions (plan_id);
create index subscriptions_created_by_idx on public.subscriptions (created_by);
create unique index subscriptions_provider_ref_idx on public.subscriptions (provider, provider_ref)
  where provider_ref is not null;

-- ---------------------------------------------------------------------------
-- usage_counters: how much of a limited feature a space uses (e.g. editor seats).
-- ---------------------------------------------------------------------------
create table public.usage_counters (
  space_id uuid not null references public.spaces (id) on delete cascade,
  feature_key text not null references public.features (key) on delete cascade,
  used int not null default 0 check (used >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (space_id, feature_key)
);

comment on table public.usage_counters is 'Usage of limited features per space, e.g. editor and viewer seats in use.';

create index usage_counters_feature_key_idx on public.usage_counters (feature_key);

-- ---------------------------------------------------------------------------
-- space_entitlements (view): space -> current subscription -> plan -> features.
-- A subscription counts while it is trialing/active/past_due and its trial or
-- period hasn't ended (design §4). Used by has_feature / feature_limit (CL-93).
-- security_invoker: callers only see spaces their RLS lets them see.
-- ---------------------------------------------------------------------------
create view public.space_entitlements
with (security_invoker = true)
as
select
  s.space_id,
  s.id as subscription_id,
  s.plan_id,
  s.status as subscription_status,
  pf.feature_key,
  f.kind as feature_kind,
  pf.limit_value
from public.subscriptions s
join public.plan_features pf on pf.plan_id = s.plan_id
join public.features f on f.key = pf.feature_key
where s.status in ('trialing', 'active', 'past_due')
  and (s.status <> 'trialing' or s.trial_ends_at > now())
  and (s.current_period_end is null or s.current_period_end > now());

comment on view public.space_entitlements is
  'Features and limits of each space''s current subscription. limit_value null = flag on / unlimited.';

-- ---------------------------------------------------------------------------
-- audit_log: insert-only history, written by triggers (CL-84).
-- ---------------------------------------------------------------------------
create table public.audit_log (
  id bigint generated always as identity primary key,
  space_id uuid not null references public.spaces (id) on delete cascade,
  -- No foreign key: the history must survive the actor's account being deleted.
  actor_id uuid default auth.uid(),
  entity text not null,
  entity_id uuid,
  action text not null check (action in ('insert', 'update', 'delete', 'rename', 'merge', 'import', 'restore')),
  old jsonb,
  new jsonb,
  created_at timestamptz not null default now()
);

comment on table public.audit_log is 'Insert-only change history, written by triggers (CL-84). Never updated or deleted by users.';

create index audit_log_entity_idx on public.audit_log (space_id, entity, entity_id);
create index audit_log_space_created_idx on public.audit_log (space_id, created_at desc);
create index audit_log_actor_id_idx on public.audit_log (actor_id);

-- Insert-only, even for roles that bypass RLS: block update; delete only when the
-- whole space goes (cascade from spaces, which runs as the table owner).
create or replace function public.audit_log_block_changes()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'audit_log is insert-only' using errcode = '42501';
end;
$$;

create trigger audit_log_no_update before update on public.audit_log
  for each row execute function public.audit_log_block_changes();

-- ---------------------------------------------------------------------------
-- templates: system templates (space_id null) and owner templates (space_id set, CAT-13).
-- ---------------------------------------------------------------------------
create table public.templates (
  id uuid primary key default gen_random_uuid(),
  space_id uuid references public.spaces (id) on delete cascade,
  key text,
  name text not null,
  description text,
  version int not null default 1 check (version >= 1),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  unique (space_id, id)
);

comment on table public.templates is 'Starter templates. space_id null = system template (migrations only); set = owner template.';

-- System template keys are unique; owner template names are unique per space.
create unique index templates_system_key_idx on public.templates (key) where space_id is null;
create unique index templates_space_name_idx on public.templates (space_id, lower(name)) where space_id is not null;
create index templates_created_by_idx on public.templates (created_by);

-- ---------------------------------------------------------------------------
-- template_categories: phases (parent_id null) and categories of a template.
-- ---------------------------------------------------------------------------
create table public.template_categories (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references public.templates (id) on delete cascade,
  parent_id uuid,
  name text not null,
  color text,
  sort_order int not null default 0,
  cost_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (template_id, id),
  -- A category's phase belongs to the same template.
  foreign key (template_id, parent_id) references public.template_categories (template_id, id) on delete cascade
);

comment on table public.template_categories is 'Phases (parent_id null) and categories of a template; copied into categories when applied.';

create index template_categories_parent_idx on public.template_categories (template_id, parent_id);
create unique index template_categories_name_idx on public.template_categories
  (template_id, coalesce(parent_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(name));

-- ---------------------------------------------------------------------------
-- updated_at triggers
-- ---------------------------------------------------------------------------
create trigger set_updated_at before update on public.plans
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.features
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.plan_features
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.subscriptions
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.usage_counters
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.templates
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.template_categories
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Row-Level Security
-- ---------------------------------------------------------------------------
alter table public.plans enable row level security;
alter table public.features enable row level security;
alter table public.plan_features enable row level security;
alter table public.subscriptions enable row level security;
alter table public.usage_counters enable row level security;
alter table public.audit_log enable row level security;
alter table public.templates enable row level security;
alter table public.template_categories enable row level security;

-- Start from no API access, then grant only what this migration's policies need.
revoke all on table
  public.plans,
  public.features,
  public.plan_features,
  public.subscriptions,
  public.usage_counters,
  public.space_entitlements,
  public.audit_log,
  public.templates,
  public.template_categories
from anon, authenticated;

grant all on table
  public.plans,
  public.features,
  public.plan_features,
  public.subscriptions,
  public.usage_counters,
  public.space_entitlements,
  public.audit_log,
  public.templates,
  public.template_categories
to service_role;

-- Global reference data: read-only for every signed-in user.
grant select on table public.plans, public.features, public.plan_features to authenticated;
-- Templates: select only (system rows now; owner rows once CL-82 adds the space policies).
grant select on table public.templates, public.template_categories to authenticated;

create policy "Signed-in users can read plans"
  on public.plans for select to authenticated
  using (true);

create policy "Signed-in users can read features"
  on public.features for select to authenticated
  using (true);

create policy "Signed-in users can read plan features"
  on public.plan_features for select to authenticated
  using (true);

create policy "Signed-in users can read system templates"
  on public.templates for select to authenticated
  using (space_id is null);

create policy "Signed-in users can read system template categories"
  on public.template_categories for select to authenticated
  using (exists (
    select 1 from public.templates t
    where t.id = template_categories.template_id and t.space_id is null
  ));
