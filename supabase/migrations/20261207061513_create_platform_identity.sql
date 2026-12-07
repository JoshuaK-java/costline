-- CL-80 Platform tables: identity.
-- profiles, spaces, space_members, space_invites, member_access, ownership_transfers.
-- Follows docs/design.md §2 (conventions + platform tables).
--
-- RLS is enabled on every table here, with NO policies yet (CL-82 adds them).
-- Until then nobody can read or write these tables through the API, which is safe.
-- Table privileges for the API roles are also granted in CL-82, together with the
-- policies, so the result is the same whether or not the project auto-grants new tables.

-- ---------------------------------------------------------------------------
-- Shared trigger: keep updated_at (and updated_by, where the table has it) current.
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  -- Only tables users edit have updated_by (design §2). Set it when the column exists.
  if to_jsonb(new) ? 'updated_by' then
    new := jsonb_populate_record(new, jsonb_build_object('updated_by', auth.uid()));
  end if;
  return new;
end;
$$;

comment on function public.set_updated_at() is
  'Before-update trigger: sets updated_at = now() and, if the table has it, updated_by = auth.uid().';

-- ---------------------------------------------------------------------------
-- profiles: one row per auth user. Users are identified by id, never email (AUTH-4).
-- ---------------------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text,
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

comment on table public.profiles is 'One row per signed-in user (id = auth.users.id). Created on first sign-in (CL-88).';

-- ---------------------------------------------------------------------------
-- spaces: a private account area. Its own id is the space id.
-- ---------------------------------------------------------------------------
create table public.spaces (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) > 0),
  owner_id uuid not null references public.profiles (id),
  currency text not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  time_zone text,
  -- The space's catch-all phase (CAT-4). Foreign key to categories added when that table exists (Sprint 04).
  catch_all_category_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  updated_by uuid references public.profiles (id) on delete set null,
  deleted_at timestamptz
);

comment on table public.spaces is 'A private account area. owner_id mirrors the single owner row in space_members.';

create index spaces_owner_id_idx on public.spaces (owner_id);

-- ---------------------------------------------------------------------------
-- space_members: who belongs to a space, with which role.
-- ---------------------------------------------------------------------------
create table public.space_members (
  space_id uuid not null references public.spaces (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  role text not null check (role in ('owner', 'editor', 'viewer')),
  status text not null default 'active' check (status in ('active', 'suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  updated_by uuid references public.profiles (id) on delete set null,
  primary key (space_id, user_id)
);

comment on table public.space_members is 'Membership of a user in a space. Exactly one owner per space.';

-- Exactly one owner per space.
create unique index space_members_one_owner_idx on public.space_members (space_id) where role = 'owner';
-- "Which spaces am I in?" lookups (RLS helpers).
create index space_members_user_id_idx on public.space_members (user_id, space_id);

-- ---------------------------------------------------------------------------
-- space_invites: pending invitations. Only the HASH of the link token is stored.
-- ---------------------------------------------------------------------------
create table public.space_invites (
  id uuid primary key default gen_random_uuid(),
  space_id uuid not null references public.spaces (id) on delete cascade,
  email text not null check (position('@' in email) > 1),
  role text not null check (role in ('editor', 'viewer')),
  token_hash text not null unique,
  -- Project access picked on the invite form; becomes member_access rows on accept.
  access jsonb not null default '{"scope": "all"}'::jsonb,
  expires_at timestamptz not null default (now() + interval '7 days'),
  status text not null default 'pending' check (status in ('pending', 'accepted', 'expired', 'cancelled')),
  accepted_by uuid references public.profiles (id) on delete set null,
  accepted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  unique (space_id, id)
);

comment on table public.space_invites is 'Invitations to a space. Stores token_hash only, never the raw link token.';

create index space_invites_space_id_idx on public.space_invites (space_id);
create index space_invites_accepted_by_idx on public.space_invites (accepted_by);
create index space_invites_created_by_idx on public.space_invites (created_by);

-- ---------------------------------------------------------------------------
-- member_access: which projects a member can see.
-- One 'all' row, or one row per group or project.
-- ---------------------------------------------------------------------------
create table public.member_access (
  id uuid primary key default gen_random_uuid(),
  space_id uuid not null,
  user_id uuid not null,
  scope text not null check (scope in ('all', 'group', 'project')),
  -- Composite foreign keys to project_groups / projects are added in Sprint 03 when those tables exist.
  group_id uuid,
  project_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  updated_by uuid references public.profiles (id) on delete set null,
  unique (space_id, id),
  -- Access belongs to a membership: removing the member removes their access.
  foreign key (space_id, user_id) references public.space_members (space_id, user_id) on delete cascade,
  -- Exactly the column matching the scope is set.
  constraint member_access_scope_target_check check (
    (scope = 'all' and group_id is null and project_id is null)
    or (scope = 'group' and group_id is not null and project_id is null)
    or (scope = 'project' and project_id is not null and group_id is null)
  )
);

comment on table public.member_access is 'Project access of a member: one ''all'' row, or one row per group or project.';

create index member_access_user_id_idx on public.member_access (user_id, space_id);
create index member_access_group_id_idx on public.member_access (group_id) where group_id is not null;
create index member_access_project_id_idx on public.member_access (project_id) where project_id is not null;
-- No duplicate grants.
create unique index member_access_all_unique_idx on public.member_access (space_id, user_id) where scope = 'all';
create unique index member_access_group_unique_idx on public.member_access (space_id, user_id, group_id) where scope = 'group';
create unique index member_access_project_unique_idx on public.member_access (space_id, user_id, project_id) where scope = 'project';

-- ---------------------------------------------------------------------------
-- ownership_transfers: handing a space to someone else. Only the token HASH is stored.
-- ---------------------------------------------------------------------------
create table public.ownership_transfers (
  id uuid primary key default gen_random_uuid(),
  space_id uuid not null references public.spaces (id) on delete cascade,
  from_user uuid not null references public.profiles (id) on delete cascade,
  to_user uuid references public.profiles (id) on delete cascade,
  to_email text not null check (position('@' in to_email) > 1),
  token_hash text not null unique,
  previous_owner_role text not null check (previous_owner_role in ('editor', 'viewer', 'leave')),
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined', 'expired', 'cancelled')),
  expires_at timestamptz not null default (now() + interval '7 days'),
  accepted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid() references public.profiles (id) on delete set null,
  unique (space_id, id)
);

comment on table public.ownership_transfers is 'Ownership hand-over of a space. Stores token_hash only. At most one pending per space.';

-- At most one pending transfer per space.
create unique index ownership_transfers_one_pending_idx on public.ownership_transfers (space_id) where status = 'pending';
create index ownership_transfers_from_user_idx on public.ownership_transfers (from_user);
create index ownership_transfers_to_user_idx on public.ownership_transfers (to_user);
create index ownership_transfers_created_by_idx on public.ownership_transfers (created_by);

-- Remaining foreign-key indexes (created_by / updated_by).
create index spaces_created_by_idx on public.spaces (created_by);
create index spaces_updated_by_idx on public.spaces (updated_by);
create index space_members_created_by_idx on public.space_members (created_by);
create index space_members_updated_by_idx on public.space_members (updated_by);
create index member_access_created_by_idx on public.member_access (created_by);
create index member_access_updated_by_idx on public.member_access (updated_by);

-- ---------------------------------------------------------------------------
-- updated_at triggers
-- ---------------------------------------------------------------------------
create trigger set_updated_at before update on public.profiles
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.spaces
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.space_members
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.space_invites
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.member_access
  for each row execute function public.set_updated_at();
create trigger set_updated_at before update on public.ownership_transfers
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Row-Level Security: on, no policies yet (CL-82).
-- ---------------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.spaces enable row level security;
alter table public.space_members enable row level security;
alter table public.space_invites enable row level security;
alter table public.member_access enable row level security;
alter table public.ownership_transfers enable row level security;

-- No API access until CL-82 grants it together with the policies.
revoke all on table
  public.profiles,
  public.spaces,
  public.space_members,
  public.space_invites,
  public.member_access,
  public.ownership_transfers
from anon, authenticated;

grant all on table
  public.profiles,
  public.spaces,
  public.space_members,
  public.space_invites,
  public.member_access,
  public.ownership_transfers
to service_role;
