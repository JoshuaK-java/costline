-- CL-82 Row-Level Security for every platform table + attachments storage policies.
-- Follows docs/design.md §3 (helper functions, policy pattern) and ADR 0007.
--
-- Pattern: policies call small helper functions (security definer, stable, empty search_path),
-- never inline sub-selects on space_members. Helpers read space_members as the table owner, so a
-- policy on space_members can use them without recursing into its own policy.
--
-- Not here yet (their tables arrive in Sprint 03+):
--   can_see_project(project_id)    → with projects / member_access FKs (CL-101, CL-108)
--   storage "transaction is visible" check → with transactions (design §3 Storage)

-- ===========================================================================
-- Helper functions
-- ===========================================================================

-- The current user is an ACTIVE member of the space (any role).
create or replace function public.is_space_member(p_space uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.space_members m
    where m.space_id = p_space
      and m.user_id = (select auth.uid())
      and m.status = 'active'
  );
$$;

-- The current user's role in the space ('owner' | 'editor' | 'viewer'), or null when they aren't
-- an active member.
create or replace function public.space_role(p_space uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select m.role
  from public.space_members m
  where m.space_id = p_space
    and m.user_id = (select auth.uid())
    and m.status = 'active';
$$;

-- The space's subscription allows writing: a current (trialing / active / past_due) subscription
-- whose trial or period hasn't ended (design §4, ENT-3). Same rule as the space_entitlements view.
create or replace function public.space_is_writable(p_space uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.subscriptions s
    where s.space_id = p_space
      and s.status in ('trialing', 'active', 'past_due')
      and (s.status <> 'trialing' or s.trial_ends_at > now())
      and (s.current_period_end is null or s.current_period_end > now())
  );
$$;

-- The current user may change content in the space: owner or editor, and the space is writable.
-- Viewers never can; nobody can once the subscription has ended (reads keep working).
create or replace function public.can_edit_space(p_space uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.space_role(p_space) in ('owner', 'editor'), false)
     and public.space_is_writable(p_space);
$$;

-- The current user shares at least one space with p_user (both active members). Used so members
-- can see each other's display names.
create or replace function public.shares_space_with(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.space_members mine
    join public.space_members theirs on theirs.space_id = mine.space_id
    where mine.user_id = (select auth.uid())
      and mine.status = 'active'
      and theirs.user_id = p_user
      and theirs.status = 'active'
  );
$$;

-- The space id in a storage path `<space_id>/<transaction_id>/<file>`, or null if the first
-- folder isn't a uuid (so a malformed path is refused instead of raising a cast error).
create or replace function public.storage_space_id(p_name text)
returns uuid
language sql
immutable
set search_path = ''
as $$
  select case
    when split_part(p_name, '/', 1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then split_part(p_name, '/', 1)::uuid
  end;
$$;

comment on function public.is_space_member(uuid) is 'RLS helper: current user is an active member of the space.';
comment on function public.space_role(uuid) is 'RLS helper: current user''s active role in the space, or null.';
comment on function public.space_is_writable(uuid) is 'RLS helper: the space has a current, unexpired subscription.';
comment on function public.can_edit_space(uuid) is 'RLS helper: owner/editor and the space is writable.';
comment on function public.shares_space_with(uuid) is 'RLS helper: current user and p_user are active members of a common space.';
comment on function public.storage_space_id(text) is 'First folder of a storage path as a uuid, or null.';

-- Helpers are for policies and signed-in users only.
revoke execute on function
  public.is_space_member(uuid),
  public.space_role(uuid),
  public.space_is_writable(uuid),
  public.can_edit_space(uuid),
  public.shares_space_with(uuid),
  public.storage_space_id(text)
from public, anon;

grant execute on function
  public.is_space_member(uuid),
  public.space_role(uuid),
  public.space_is_writable(uuid),
  public.can_edit_space(uuid),
  public.shares_space_with(uuid),
  public.storage_space_id(text)
to authenticated, service_role;

-- set_updated_at() is a trigger function; nobody calls it directly.
revoke execute on function public.set_updated_at() from public, anon, authenticated;

-- ===========================================================================
-- Table privileges for signed-in users (auto-grant is off on the hosted projects).
-- Privileges open the table; the policies below decide which rows. anon gets nothing.
-- ===========================================================================
grant select, update on table public.profiles to authenticated;
grant select, update on table public.spaces to authenticated;
grant select, insert, update, delete on table public.space_members to authenticated;
grant select, insert, update, delete on table public.space_invites to authenticated;
grant select, insert, update, delete on table public.member_access to authenticated;
grant select, insert, update, delete on table public.ownership_transfers to authenticated;
grant select on table public.subscriptions to authenticated;
grant select on table public.usage_counters to authenticated;
grant select on table public.space_entitlements to authenticated;
grant select on table public.audit_log to authenticated;
grant insert, update, delete on table public.templates, public.template_categories to authenticated;
-- (select on plans, features, plan_features, templates, template_categories: CL-81)

-- ===========================================================================
-- profiles: own row, plus display names of people who share a space. Update own row only.
-- Created by the first-sign-in trigger (CL-88), never inserted through the API.
-- ===========================================================================
create policy "Users read their own profile and people in their spaces"
  on public.profiles for select to authenticated
  using (id = (select auth.uid()) or public.shares_space_with(id));

create policy "Users update their own profile"
  on public.profiles for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- ===========================================================================
-- spaces: members read; only the owner updates. Created by the first-sign-in trigger,
-- deleted by the admin job.
-- ===========================================================================
create policy "Members read their spaces"
  on public.spaces for select to authenticated
  using (public.is_space_member(id));

create policy "Owners update their space"
  on public.spaces for update to authenticated
  using (public.space_role(id) = 'owner')
  -- owner_id changes only through an ownership transfer (security definer RPC).
  with check (public.space_role(id) = 'owner' and owner_id = (select auth.uid()));

-- ===========================================================================
-- Members, invites, access, transfers: the owner sees and manages every row of the space;
-- a member sees their own rows. Accepting invites / transfers goes through security definer
-- RPCs (MEM cards), not these policies.
-- ===========================================================================

-- space_members
create policy "Owners read all members; members read their own row"
  on public.space_members for select to authenticated
  using (public.space_role(space_id) = 'owner' or user_id = (select auth.uid()));

create policy "Owners add members"
  on public.space_members for insert to authenticated
  with check (public.space_role(space_id) = 'owner' and role <> 'owner');

create policy "Owners change members"
  on public.space_members for update to authenticated
  using (public.space_role(space_id) = 'owner' and role <> 'owner')
  with check (public.space_role(space_id) = 'owner' and role <> 'owner');

create policy "Owners remove members"
  on public.space_members for delete to authenticated
  using (public.space_role(space_id) = 'owner' and role <> 'owner');

-- space_invites
create policy "Owners read invites; invitees read the invite they accepted"
  on public.space_invites for select to authenticated
  using (public.space_role(space_id) = 'owner' or accepted_by = (select auth.uid()));

create policy "Owners create invites"
  on public.space_invites for insert to authenticated
  with check (public.space_role(space_id) = 'owner');

create policy "Owners change invites"
  on public.space_invites for update to authenticated
  using (public.space_role(space_id) = 'owner')
  with check (public.space_role(space_id) = 'owner');

create policy "Owners delete invites"
  on public.space_invites for delete to authenticated
  using (public.space_role(space_id) = 'owner');

-- member_access
create policy "Owners read all access; members read their own"
  on public.member_access for select to authenticated
  using (public.space_role(space_id) = 'owner' or user_id = (select auth.uid()));

create policy "Owners grant access"
  on public.member_access for insert to authenticated
  with check (public.space_role(space_id) = 'owner');

create policy "Owners change access"
  on public.member_access for update to authenticated
  using (public.space_role(space_id) = 'owner')
  with check (public.space_role(space_id) = 'owner');

create policy "Owners revoke access"
  on public.member_access for delete to authenticated
  using (public.space_role(space_id) = 'owner');

-- ownership_transfers
create policy "Owners read transfers; recipients read theirs"
  on public.ownership_transfers for select to authenticated
  using (
    public.space_role(space_id) = 'owner'
    or from_user = (select auth.uid())
    or to_user = (select auth.uid())
  );

create policy "Owners start a transfer"
  on public.ownership_transfers for insert to authenticated
  with check (public.space_role(space_id) = 'owner' and from_user = (select auth.uid()));

create policy "Owners change their transfer"
  on public.ownership_transfers for update to authenticated
  using (public.space_role(space_id) = 'owner')
  with check (public.space_role(space_id) = 'owner' and from_user = (select auth.uid()));

create policy "Owners delete a transfer"
  on public.ownership_transfers for delete to authenticated
  using (public.space_role(space_id) = 'owner');

-- ===========================================================================
-- Billing: members read their space's subscription and usage (the app needs the entitlements
-- of the current space for every member, ENT-2). Nobody writes through the API: changes come
-- from the first-sign-in trigger, security definer RPCs and the billing webhooks (secret key).
-- ===========================================================================
create policy "Members read their space's subscription"
  on public.subscriptions for select to authenticated
  using (public.is_space_member(space_id));

create policy "Members read their space's usage"
  on public.usage_counters for select to authenticated
  using (public.is_space_member(space_id));

-- ===========================================================================
-- audit_log: the space owner reads it; nobody writes through the API (triggers only, CL-84).
-- ===========================================================================
create policy "Owners read their space's audit log"
  on public.audit_log for select to authenticated
  using (public.space_role(space_id) = 'owner');

-- ===========================================================================
-- Templates: everyone signed in reads system templates (space_id null); members of a space read
-- its owner templates (CAT-13); the owner manages them. One select policy per table (replacing
-- CL-81's system-only ones) so Postgres evaluates a single policy per row.
-- ===========================================================================
drop policy "Signed-in users can read system templates" on public.templates;
drop policy "Signed-in users can read system template categories" on public.template_categories;

create policy "Signed-in users read system templates and their space's templates"
  on public.templates for select to authenticated
  using (space_id is null or public.is_space_member(space_id));

create policy "Owners create templates"
  on public.templates for insert to authenticated
  with check (space_id is not null and public.space_role(space_id) = 'owner');

create policy "Owners change templates"
  on public.templates for update to authenticated
  using (space_id is not null and public.space_role(space_id) = 'owner')
  with check (space_id is not null and public.space_role(space_id) = 'owner');

create policy "Owners delete templates"
  on public.templates for delete to authenticated
  using (space_id is not null and public.space_role(space_id) = 'owner');

-- template_categories follow their template. `templates` RLS applies inside the sub-select, so
-- "visible template" means exactly the rule above.
create policy "Signed-in users read categories of templates they can see"
  on public.template_categories for select to authenticated
  using (exists (select 1 from public.templates t where t.id = template_categories.template_id));

create policy "Owners add template categories"
  on public.template_categories for insert to authenticated
  with check (exists (
    select 1 from public.templates t
    where t.id = template_categories.template_id
      and t.space_id is not null
      and public.space_role(t.space_id) = 'owner'
  ));

create policy "Owners change template categories"
  on public.template_categories for update to authenticated
  using (exists (
    select 1 from public.templates t
    where t.id = template_categories.template_id
      and t.space_id is not null
      and public.space_role(t.space_id) = 'owner'
  ))
  with check (exists (
    select 1 from public.templates t
    where t.id = template_categories.template_id
      and t.space_id is not null
      and public.space_role(t.space_id) = 'owner'
  ));

create policy "Owners delete template categories"
  on public.template_categories for delete to authenticated
  using (exists (
    select 1 from public.templates t
    where t.id = template_categories.template_id
      and t.space_id is not null
      and public.space_role(t.space_id) = 'owner'
  ));

-- ===========================================================================
-- Storage: bucket `attachments`, path `<space_id>/<transaction_id>/<attachment_id>-<file name>`.
-- Members read their spaces' folders; owners and editors (writable space) upload, change and
-- delete there. Nothing for anon. When transactions exist, a "transaction is visible" check is
-- added on top (design §3 Storage).
-- ===========================================================================
create policy "Members read their space's attachments"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'attachments'
    and public.is_space_member(public.storage_space_id(name))
  );

create policy "Editors upload attachments to their space"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'attachments'
    and public.can_edit_space(public.storage_space_id(name))
  );

create policy "Editors change attachments in their space"
  on storage.objects for update to authenticated
  using (
    bucket_id = 'attachments'
    and public.can_edit_space(public.storage_space_id(name))
  )
  with check (
    bucket_id = 'attachments'
    and public.can_edit_space(public.storage_space_id(name))
  );

create policy "Editors delete attachments in their space"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'attachments'
    and public.can_edit_space(public.storage_space_id(name))
  );
