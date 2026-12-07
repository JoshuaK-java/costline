-- CL-126 Money layer: project_groups, projects, project_tags.
-- Follows docs/design.md §2 (CostLine tables) and §3 (policy pattern), ADR 0007.
-- Decisions: one group per project (CL-15); parent_id kept but unused in Release 1 (CL-16).

-- ---------------------------------------------------------------------------
-- project_groups (SPC-5): space-wide lookup, managed by the owner.
-- ---------------------------------------------------------------------------
create table public.project_groups (
  id uuid primary key default gen_random_uuid(),
  space_id uuid not null references public.spaces (id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  color text,
  sort_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  updated_by uuid references public.profiles (id) on delete set null,
  deleted_at timestamptz,
  unique (space_id, id)
);

comment on table public.project_groups is 'Groups of projects (SPC-5). One group per project (CL-15).';

create unique index project_groups_name_idx on public.project_groups (space_id, lower(name)) where deleted_at is null;
create index project_groups_created_by_idx on public.project_groups (created_by);
create index project_groups_updated_by_idx on public.project_groups (updated_by);

-- ---------------------------------------------------------------------------
-- projects: the houses / jobs inside a space.
-- ---------------------------------------------------------------------------
create table public.projects (
  id uuid primary key default gen_random_uuid(),
  space_id uuid not null references public.spaces (id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  address text,
  start_date date,
  end_date date,
  status text not null default 'active'
    check (status in ('planning', 'active', 'on_hold', 'completed', 'archived')),
  type text not null default 'construction',
  group_id uuid,
  -- Parts of a project (CL-16): kept in the schema, unused in Release 1 (see the check below).
  parent_id uuid,
  sort_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  updated_by uuid references public.profiles (id) on delete set null,
  deleted_at timestamptz,
  unique (space_id, id),
  -- Composite FKs: a project's group and parent are always in the same space.
  foreign key (space_id, group_id) references public.project_groups (space_id, id) on delete set null (group_id),
  foreign key (space_id, parent_id) references public.projects (space_id, id),
  constraint projects_dates_check check (end_date is null or start_date is null or end_date >= start_date),
  -- Release 1 has no parts (CL-16, CL-166 in Backlog). Drop this check when parts ship.
  constraint projects_no_parts_yet check (parent_id is null)
);

comment on table public.projects is 'Projects (houses / jobs) in a space. One group per project; parent_id unused in Release 1.';

create unique index projects_name_idx on public.projects (space_id, lower(name)) where deleted_at is null;
create index projects_group_idx on public.projects (space_id, group_id);
create index projects_parent_idx on public.projects (space_id, parent_id);
create index projects_created_by_idx on public.projects (created_by);
create index projects_updated_by_idx on public.projects (updated_by);

-- ---------------------------------------------------------------------------
-- project_tags (SPC-10): filter-only labels, never used for access (CL-15).
-- ---------------------------------------------------------------------------
create table public.project_tags (
  space_id uuid not null,
  project_id uuid not null,
  tag text not null check (length(trim(tag)) > 0),
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  primary key (project_id, tag),
  foreign key (space_id, project_id) references public.projects (space_id, id) on delete cascade
);

comment on table public.project_tags is 'Filter-only project labels (SPC-10). Never used for access.';

create unique index project_tags_tag_idx on public.project_tags (project_id, lower(tag));
create index project_tags_space_tag_idx on public.project_tags (space_id, lower(tag));
create index project_tags_space_project_idx on public.project_tags (space_id, project_id);
create index project_tags_created_by_idx on public.project_tags (created_by);

-- ---------------------------------------------------------------------------
-- member_access → groups / projects (left open in CL-80). Composite, so access rows can only
-- point at groups and projects of the same space. Deleting a group / project removes the grant.
-- ---------------------------------------------------------------------------
alter table public.member_access
  add constraint member_access_group_fk
    foreign key (space_id, group_id) references public.project_groups (space_id, id) on delete cascade,
  add constraint member_access_project_fk
    foreign key (space_id, project_id) references public.projects (space_id, id) on delete cascade;

create index member_access_space_group_idx on public.member_access (space_id, group_id) where group_id is not null;
create index member_access_space_project_idx on public.member_access (space_id, project_id) where project_id is not null;

-- ---------------------------------------------------------------------------
-- Triggers: updated_at, audit (CL-84)
-- ---------------------------------------------------------------------------
create trigger set_updated_at before update on public.project_groups
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.projects
  for each row execute function public.set_updated_at();

create trigger audit after insert or update or delete on public.project_groups
  for each row execute function public.audit_row();
create trigger audit after insert or update or delete on public.projects
  for each row execute function public.audit_row();

-- ---------------------------------------------------------------------------
-- RLS (design §3). Reads: any active member; project-level access (can_see_project) is added in
-- CL-108. Writes: groups and creating / deleting projects are owner only (MEM-4, MEM-4c);
-- owners and editors may edit projects and their tags while the space is writable.
-- ---------------------------------------------------------------------------
alter table public.project_groups enable row level security;
alter table public.projects enable row level security;
alter table public.project_tags enable row level security;

grant select, insert, update, delete on table public.project_groups, public.projects, public.project_tags to authenticated;
grant all on table public.project_groups, public.projects, public.project_tags to service_role;

-- project_groups
create policy "Members read project groups"
  on public.project_groups for select to authenticated
  using (public.is_space_member(space_id));

create policy "Owners create project groups"
  on public.project_groups for insert to authenticated
  with check (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));

create policy "Owners change project groups"
  on public.project_groups for update to authenticated
  using (public.space_role(space_id) = 'owner')
  with check (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));

create policy "Owners delete project groups"
  on public.project_groups for delete to authenticated
  using (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));

-- projects
create policy "Members read projects"
  on public.projects for select to authenticated
  using (public.is_space_member(space_id));

create policy "Owners create projects"
  on public.projects for insert to authenticated
  with check (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));

create policy "Owners and editors change projects"
  on public.projects for update to authenticated
  using (public.can_edit_space(space_id))
  with check (public.can_edit_space(space_id));

create policy "Owners delete projects"
  on public.projects for delete to authenticated
  using (public.space_role(space_id) = 'owner' and public.space_is_writable(space_id));

-- project_tags
create policy "Members read project tags"
  on public.project_tags for select to authenticated
  using (public.is_space_member(space_id));

create policy "Owners and editors add project tags"
  on public.project_tags for insert to authenticated
  with check (public.can_edit_space(space_id));

create policy "Owners and editors remove project tags"
  on public.project_tags for delete to authenticated
  using (public.can_edit_space(space_id));
