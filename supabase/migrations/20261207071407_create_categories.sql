-- CL-127 Money layer: categories (phase → category tree) and category_aliases.
-- Follows docs/design.md §2 (CostLine tables) and §3 (policy pattern), ADR 0007.
-- templates / template_categories already exist (CL-81).
-- Decisions: default_work_type null by default (CL-12); one level of nesting (phase → category).

-- ---------------------------------------------------------------------------
-- categories: parent_id null = a phase; otherwise a category under a phase.
-- ---------------------------------------------------------------------------
create table public.categories (
  id uuid primary key default gen_random_uuid(),
  space_id uuid not null references public.spaces (id) on delete cascade,
  parent_id uuid,
  name text not null check (length(trim(name)) > 0),
  color text,
  sort_order int not null default 0,
  cost_code text,
  kind text not null default 'expense' check (kind in ('expense', 'income')),
  stream text not null default 'build',
  -- CL-12: optional default for new allocations; null until the owner sets it.
  default_work_type text check (default_work_type in ('labor', 'material', 'labor_material')),
  -- Template it was copied from (CAT-12: copied, not linked). May be a system template.
  source_template_id uuid references public.templates (id) on delete set null,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  updated_by uuid references public.profiles (id) on delete set null,
  deleted_at timestamptz,
  unique (space_id, id),
  -- A category's phase is always in the same space. A phase with categories can't be hard-deleted.
  foreign key (space_id, parent_id) references public.categories (space_id, id),
  constraint categories_not_own_parent check (parent_id is null or parent_id <> id)
);

comment on table public.categories is 'Phases (parent_id null) and categories (one level under a phase). CAT-1..CAT-9.';

-- CAT-7: names unique per space (phases and categories together), case-insensitive, among live rows.
create unique index categories_name_idx on public.categories (space_id, lower(name))
  where archived_at is null and deleted_at is null;
create index categories_parent_idx on public.categories (space_id, parent_id);
create index categories_source_template_idx on public.categories (source_template_id);
create index categories_created_by_idx on public.categories (created_by);
create index categories_updated_by_idx on public.categories (updated_by);

-- One level only: a parent must be a phase, and a phase that has categories can't get a parent.
create function public.categories_one_level()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.parent_id is null then
    return new;
  end if;
  if exists (select 1 from public.categories c where c.id = new.parent_id and c.parent_id is not null) then
    raise exception 'A category can only sit under a phase (one level)'
      using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.categories c where c.parent_id = new.id) then
    raise exception 'A phase with categories can''t be moved under another phase'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

create trigger one_level before insert or update of parent_id on public.categories
  for each row execute function public.categories_one_level();

-- ---------------------------------------------------------------------------
-- category_aliases (CAT-6, CAT-8): old names kept after a rename or merge, so search still finds them.
-- ---------------------------------------------------------------------------
create table public.category_aliases (
  id uuid primary key default gen_random_uuid(),
  space_id uuid not null,
  category_id uuid not null,
  alias text not null check (length(trim(alias)) > 0),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  unique (space_id, id),
  foreign key (space_id, category_id) references public.categories (space_id, id) on delete cascade
);

comment on table public.category_aliases is 'Old category names (CAT-6, CAT-8). Unique per space, case-insensitive.';

create unique index category_aliases_alias_idx on public.category_aliases (space_id, lower(alias));
create index category_aliases_category_idx on public.category_aliases (space_id, category_id);
create index category_aliases_created_by_idx on public.category_aliases (created_by);

-- ---------------------------------------------------------------------------
-- spaces.catch_all_category_id (CAT-4, left open in CL-80) → a category of the same space.
-- ---------------------------------------------------------------------------
alter table public.spaces
  add constraint spaces_catch_all_category_fk
    foreign key (id, catch_all_category_id) references public.categories (space_id, id)
    on delete set null (catch_all_category_id);

create index spaces_catch_all_category_idx on public.spaces (id, catch_all_category_id)
  where catch_all_category_id is not null;

-- ---------------------------------------------------------------------------
-- Triggers: updated_at, audit (CL-84)
-- ---------------------------------------------------------------------------
create trigger set_updated_at before update on public.categories
  for each row execute function public.set_updated_at();

create trigger audit after insert or update or delete on public.categories
  for each row execute function public.audit_row();
create trigger audit after insert or update or delete on public.category_aliases
  for each row execute function public.audit_row();

-- ---------------------------------------------------------------------------
-- RLS (design §3). Reads: any active member. Writes: owner only (MEM-4c: editors can't rename or
-- delete shared lookups), while the space is writable.
-- ---------------------------------------------------------------------------
alter table public.categories enable row level security;
alter table public.category_aliases enable row level security;

grant select, insert, update, delete on table public.categories to authenticated;
grant select, insert, delete on table public.category_aliases to authenticated;
grant all on table public.categories, public.category_aliases to service_role;

-- categories
create policy "Members read categories"
  on public.categories for select to authenticated
  using (public.is_space_member(space_id));

create policy "Owners create categories"
  on public.categories for insert to authenticated
  with check (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));

create policy "Owners change categories"
  on public.categories for update to authenticated
  using (public.space_role(space_id) = 'owner')
  with check (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));

create policy "Owners delete categories"
  on public.categories for delete to authenticated
  using (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));

-- category_aliases (no update: remove and add instead)
create policy "Members read category aliases"
  on public.category_aliases for select to authenticated
  using (public.is_space_member(space_id));

create policy "Owners add category aliases"
  on public.category_aliases for insert to authenticated
  with check (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));

create policy "Owners remove category aliases"
  on public.category_aliases for delete to authenticated
  using (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));
