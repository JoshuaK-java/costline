-- CL-83 Isolation test (acceptance test 5): one user can NEVER read or change another user's data.
-- Alice and Bob each own a space with a row in every space-scoped table and a stored file.
-- Signed in as Alice: 0 of Bob's rows from every table, and every write into Bob's space is
-- refused (permission error) or changes 0 rows.
--
-- RULE: every new table with a space_id gets a line here. The "coverage" check at the end fails
-- when a table exists that this file doesn't list.
-- Made-up users only; everything is rolled back.
begin;
select plan(70);

-- ---------------------------------------------------------------------------
-- Test helper (rolled back with the transaction): runs a write as the current user and returns
-- true when it was refused by permissions / RLS or changed no rows. Any other error is re-raised,
-- so a typo can't pass as "refused".
-- ---------------------------------------------------------------------------
create schema isolation_tests;
grant usage on schema isolation_tests to authenticated;

create function isolation_tests.blocked(p_sql text)
returns boolean
language plpgsql
as $$
declare
  v_rows int;
begin
  execute p_sql;
  get diagnostics v_rows = row_count;
  return v_rows = 0;
exception
  when insufficient_privilege then
    return true; -- 42501: no grant, or the row fails an RLS check
end;
$$;
grant execute on function isolation_tests.blocked(text) to authenticated;

-- ---------------------------------------------------------------------------
-- Arrange (as the table owner)
-- ---------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000a11c', 'alice@example.test', '{"full_name": "Alice Sample"}'),
  ('00000000-0000-0000-0000-000000000b0b', 'bob@example.test', '{"full_name": "Bob Sample"}');
-- The first-sign-in trigger gave each a "My space"; use fixed ids instead so the checks can name them.
delete from public.spaces where name = 'My space';

insert into public.spaces (id, name, owner_id) values
  ('00000000-0000-0000-0000-0000000a5ace', 'Alice space', '00000000-0000-0000-0000-00000000a11c'),
  ('00000000-0000-0000-0000-0000000b5ace', 'Bob space', '00000000-0000-0000-0000-000000000b0b');
insert into public.space_members (space_id, user_id, role) values
  ('00000000-0000-0000-0000-0000000a5ace', '00000000-0000-0000-0000-00000000a11c', 'owner'),
  ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-000000000b0b', 'owner');
insert into public.subscriptions (space_id, plan_id, status, trial_ends_at) values
  ('00000000-0000-0000-0000-0000000a5ace', 'trial', 'trialing', now() + interval '14 days'),
  ('00000000-0000-0000-0000-0000000b5ace', 'trial', 'trialing', now() + interval '14 days');

-- Bob's data in every space-scoped table.
insert into public.space_invites (space_id, email, role, token_hash, created_by) values
  ('00000000-0000-0000-0000-0000000b5ace', 'friend@example.test', 'viewer', 'bob-invite-hash',
   '00000000-0000-0000-0000-000000000b0b');
insert into public.member_access (space_id, user_id, scope) values
  ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-000000000b0b', 'all');
insert into public.ownership_transfers (space_id, from_user, to_email, token_hash, previous_owner_role) values
  ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-000000000b0b', 'friend@example.test',
   'bob-transfer-hash', 'viewer');
insert into public.features (key, kind) values ('isolation.seats', 'limit') on conflict (key) do nothing;
insert into public.usage_counters (space_id, feature_key, used) values
  ('00000000-0000-0000-0000-0000000b5ace', 'isolation.seats', 1);
insert into public.templates (id, space_id, name) values
  ('00000000-0000-0000-0000-00000000b7e1', '00000000-0000-0000-0000-0000000b5ace', 'Bob template');
insert into public.template_categories (template_id, name) values
  ('00000000-0000-0000-0000-00000000b7e1', 'Bob phase');
insert into public.project_groups (id, space_id, name) values
  ('00000000-0000-0000-0000-00000000b6e0', '00000000-0000-0000-0000-0000000b5ace', 'Bob group');
insert into public.projects (id, space_id, name, group_id) values
  ('00000000-0000-0000-0000-00000000b0e0', '00000000-0000-0000-0000-0000000b5ace', 'Bob house',
   '00000000-0000-0000-0000-00000000b6e0');
insert into public.project_tags (space_id, project_id, tag) values
  ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-00000000b0e0', 'bob-tag');
insert into public.categories (id, space_id, name) values
  ('00000000-0000-0000-0000-00000000bca7', '00000000-0000-0000-0000-0000000b5ace', 'Bob phase');
insert into public.category_aliases (space_id, category_id, alias) values
  ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-00000000bca7', 'Bob old name');
-- audit_log: Bob's membership insert above already wrote one.
insert into storage.objects (bucket_id, name) values
  ('attachments', '00000000-0000-0000-0000-0000000b5ace/00000000-0000-0000-0000-000000000001/bob-receipt.jpg');

select isnt_empty(
  $$ select 1 from public.audit_log where space_id = '00000000-0000-0000-0000-0000000b5ace' $$,
  'arrange: Bob''s space has audit entries'
);

-- ---------------------------------------------------------------------------
-- Act as Alice
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-00000000a11c", "role": "authenticated"}', true);

-- Sanity: Alice does see her own space (so the 0-row checks below aren't empty by accident).
select results_eq($$ select id from public.spaces $$,
  $$ values ('00000000-0000-0000-0000-0000000a5ace'::uuid) $$, 'Alice sees exactly her own space');

-- READ: 0 of Bob's rows anywhere ------------------------------------------------------------
select is_empty($$ select 1 from public.spaces where id = '00000000-0000-0000-0000-0000000b5ace' $$,
  'Alice reads 0 rows of Bob''s space: spaces');
select is_empty($$ select 1 from public.profiles where id = '00000000-0000-0000-0000-000000000b0b' $$,
  'Alice reads 0 rows of Bob: profiles');
select is_empty(
  format('select 1 from public.%I where space_id = %L', t, '00000000-0000-0000-0000-0000000b5ace'),
  format('Alice reads 0 rows of Bob''s space: %s', t)
)
from unnest(array[
  'audit_log', 'categories', 'category_aliases', 'member_access', 'ownership_transfers', 'project_groups', 'project_tags', 'projects',
  'space_entitlements', 'space_invites', 'space_members', 'subscriptions', 'templates', 'usage_counters'
]) as t
order by t;
select is_empty(
  $$ select 1 from public.template_categories where template_id = '00000000-0000-0000-0000-00000000b7e1' $$,
  'Alice reads 0 rows of Bob''s space: template_categories'
);
select is_empty(
  $$ select 1 from storage.objects where bucket_id = 'attachments'
     and name like '00000000-0000-0000-0000-0000000b5ace/%' $$,
  'Alice can''t list or download Bob''s files'
);

-- WRITE: every insert / update / delete into Bob's space is refused --------------------------------
select ok(isolation_tests.blocked(q), d)
from (values
  -- spaces / profiles
  ($$ update public.spaces set name = 'Hacked' where id = '00000000-0000-0000-0000-0000000b5ace' $$, 'update Bob''s space'),
  ($$ delete from public.spaces where id = '00000000-0000-0000-0000-0000000b5ace' $$, 'delete Bob''s space'),
  ($$ update public.profiles set display_name = 'Hacked' where id = '00000000-0000-0000-0000-000000000b0b' $$, 'update Bob''s profile'),
  -- space_members
  ($$ insert into public.space_members (space_id, user_id, role)
     values ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-00000000a11c', 'editor') $$, 'join Bob''s space'),
  ($$ update public.space_members set status = 'suspended' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'change Bob''s members'),
  ($$ delete from public.space_members where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'remove Bob''s members'),
  -- space_invites
  ($$ insert into public.space_invites (space_id, email, role, token_hash)
     values ('00000000-0000-0000-0000-0000000b5ace', 'alice@example.test', 'editor', 'alice-hash') $$, 'invite into Bob''s space'),
  ($$ update public.space_invites set role = 'editor' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'change Bob''s invites'),
  ($$ delete from public.space_invites where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'delete Bob''s invites'),
  -- member_access
  ($$ insert into public.member_access (space_id, user_id, scope, project_id)
     values ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-000000000b0b', 'project', gen_random_uuid()) $$, 'grant access in Bob''s space'),
  ($$ update public.member_access set scope = 'all' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'change access in Bob''s space'),
  ($$ delete from public.member_access where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'revoke access in Bob''s space'),
  -- ownership_transfers
  ($$ insert into public.ownership_transfers (space_id, from_user, to_email, token_hash, previous_owner_role)
     values ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-00000000a11c', 'alice@example.test', 'alice-transfer', 'leave') $$, 'start a transfer of Bob''s space'),
  ($$ update public.ownership_transfers set to_email = 'alice@example.test' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'redirect Bob''s transfer'),
  ($$ delete from public.ownership_transfers where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'cancel Bob''s transfer'),
  -- subscriptions
  ($$ insert into public.subscriptions (space_id, plan_id, status, current_period_end)
     values ('00000000-0000-0000-0000-0000000b5ace', 'trial', 'active', null) $$, 'add a subscription to Bob''s space'),
  ($$ update public.subscriptions set status = 'canceled' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'cancel Bob''s subscription'),
  ($$ delete from public.subscriptions where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'delete Bob''s subscription'),
  -- usage_counters
  ($$ insert into public.usage_counters (space_id, feature_key, used)
     values ('00000000-0000-0000-0000-0000000b5ace', 'isolation.seats', 0) $$, 'add usage to Bob''s space'),
  ($$ update public.usage_counters set used = 0 where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'reset Bob''s usage'),
  ($$ delete from public.usage_counters where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'delete Bob''s usage'),
  -- audit_log
  ($$ insert into public.audit_log (space_id, entity, action)
     values ('00000000-0000-0000-0000-0000000b5ace', 'spaces', 'update') $$, 'write into Bob''s audit log'),
  ($$ update public.audit_log set action = 'merge' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'change Bob''s audit log'),
  ($$ delete from public.audit_log where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'delete Bob''s audit log'),
  -- templates / template_categories
  ($$ insert into public.templates (space_id, name)
     values ('00000000-0000-0000-0000-0000000b5ace', 'Alice was here') $$, 'add a template to Bob''s space'),
  ($$ update public.templates set name = 'Hacked' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'rename Bob''s template'),
  ($$ delete from public.templates where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'delete Bob''s template'),
  ($$ insert into public.template_categories (template_id, name)
     values ('00000000-0000-0000-0000-00000000b7e1', 'Alice phase') $$, 'add a category to Bob''s template'),
  ($$ update public.template_categories set name = 'Hacked' where template_id = '00000000-0000-0000-0000-00000000b7e1' $$, 'rename Bob''s template categories'),
  ($$ delete from public.template_categories where template_id = '00000000-0000-0000-0000-00000000b7e1' $$, 'delete Bob''s template categories'),
  -- project_groups / projects / project_tags (CL-126)
  ($$ insert into public.project_groups (space_id, name)
     values ('00000000-0000-0000-0000-0000000b5ace', 'Alice group') $$, 'add a group to Bob''s space'),
  ($$ update public.project_groups set name = 'Hacked' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'rename Bob''s groups'),
  ($$ delete from public.project_groups where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'delete Bob''s groups'),
  ($$ insert into public.projects (space_id, name)
     values ('00000000-0000-0000-0000-0000000b5ace', 'Alice house') $$, 'add a project to Bob''s space'),
  ($$ update public.projects set name = 'Hacked' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'rename Bob''s projects'),
  ($$ delete from public.projects where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'delete Bob''s projects'),
  ($$ insert into public.project_tags (space_id, project_id, tag)
     values ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-00000000b0e0', 'alice-tag') $$, 'tag Bob''s project'),
  ($$ update public.project_tags set tag = 'hacked' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'change Bob''s tags'),
  ($$ delete from public.project_tags where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'remove Bob''s tags'),
  -- categories / category_aliases (CL-127)
  ($$ insert into public.categories (space_id, name)
     values ('00000000-0000-0000-0000-0000000b5ace', 'Alice phase') $$, 'add a phase to Bob''s space'),
  ($$ update public.categories set name = 'Hacked' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'rename Bob''s categories'),
  ($$ delete from public.categories where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'delete Bob''s categories'),
  ($$ insert into public.category_aliases (space_id, category_id, alias)
     values ('00000000-0000-0000-0000-0000000b5ace', '00000000-0000-0000-0000-00000000bca7', 'alice') $$, 'add an alias in Bob''s space'),
  ($$ update public.category_aliases set alias = 'hacked' where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'change Bob''s aliases'),
  ($$ delete from public.category_aliases where space_id = '00000000-0000-0000-0000-0000000b5ace' $$, 'remove Bob''s aliases'),
  -- storage
  ($$ insert into storage.objects (bucket_id, name)
     values ('attachments', '00000000-0000-0000-0000-0000000b5ace/00000000-0000-0000-0000-000000000002/alice.jpg') $$, 'upload into Bob''s folder'),
  ($$ update storage.objects set metadata = '{}'::jsonb
     where bucket_id = 'attachments' and name like '00000000-0000-0000-0000-0000000b5ace/%' $$, 'change Bob''s files')
) as w (q, d_raw)
cross join lateral (select format('Alice cannot %s', d_raw) as d) as label;

-- Bob's data is untouched (checked as the table owner) ------------------------------------------
reset role;
select results_eq(
  $$ select name from public.spaces where id = '00000000-0000-0000-0000-0000000b5ace' $$,
  $$ values ('Bob space'::text) $$,
  'Bob''s space is unchanged'
);
select is(
  (select count(*)::int from public.space_members where space_id = '00000000-0000-0000-0000-0000000b5ace'),
  1, 'Bob''s space still has only Bob'
);

-- ---------------------------------------------------------------------------
-- Coverage: every table or view with a space_id is listed in this file
-- ---------------------------------------------------------------------------
select is_empty(
  $$ select c.table_name
     from information_schema.columns c
     where c.table_schema = 'public' and c.column_name = 'space_id'
       and c.table_name not in (
         'audit_log', 'categories', 'category_aliases', 'member_access', 'ownership_transfers', 'project_groups', 'project_tags', 'projects',
         'space_entitlements', 'space_invites', 'space_members', 'subscriptions', 'templates', 'usage_counters'
       ) $$,
  'every public table with a space_id is covered by this isolation test (add new tables above)'
);

select * from finish();
rollback;
