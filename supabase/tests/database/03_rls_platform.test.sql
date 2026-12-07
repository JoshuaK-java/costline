-- CL-82 RLS on platform tables + attachments storage policies.
-- Made-up users and spaces only. Runs in a transaction and is rolled back.
--
-- Space A: owner a1, editor e1, viewer v1, suspended editor s1.  Space B: owner b1.
begin;
select plan(39);

-- ---------------------------------------------------------------------------
-- Sample data (as the table owner)
-- ---------------------------------------------------------------------------
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner-a@example.test'),
  ('00000000-0000-0000-0000-0000000000e1', 'editor-a@example.test'),
  ('00000000-0000-0000-0000-0000000000f1', 'viewer-a@example.test'),
  ('00000000-0000-0000-0000-0000000000c1', 'suspended-a@example.test'),
  ('00000000-0000-0000-0000-0000000000b1', 'owner-b@example.test');
insert into public.profiles (id, display_name) values
  ('00000000-0000-0000-0000-0000000000a1', 'Owner A'),
  ('00000000-0000-0000-0000-0000000000e1', 'Editor A'),
  ('00000000-0000-0000-0000-0000000000f1', 'Viewer A'),
  ('00000000-0000-0000-0000-0000000000c1', 'Suspended A'),
  ('00000000-0000-0000-0000-0000000000b1', 'Owner B')
on conflict (id) do update set display_name = excluded.display_name;
-- Since CL-88, a new auth user also gets their own "My space" (first-sign-in trigger). These
-- tests build their own spaces, so remove the automatic ones.
delete from public.spaces where name = 'My space';
insert into public.spaces (id, name, owner_id) values
  ('00000000-0000-0000-0000-00000000aaaa', 'Space A', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000bbbb', 'Space B', '00000000-0000-0000-0000-0000000000b1');
insert into public.space_members (space_id, user_id, role, status) values
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000a1', 'owner', 'active'),
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000e1', 'editor', 'active'),
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000f1', 'viewer', 'active'),
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000c1', 'editor', 'suspended'),
  ('00000000-0000-0000-0000-00000000bbbb', '00000000-0000-0000-0000-0000000000b1', 'owner', 'active');
insert into public.plans (id, name) values ('test_plan', 'Test plan');
insert into public.subscriptions (space_id, plan_id, status, trial_ends_at) values
  ('00000000-0000-0000-0000-00000000aaaa', 'test_plan', 'trialing', now() + interval '14 days'),
  ('00000000-0000-0000-0000-00000000bbbb', 'test_plan', 'trialing', now() + interval '14 days');
insert into public.audit_log (space_id, entity, entity_id, action) values
  ('00000000-0000-0000-0000-00000000aaaa', 'spaces', '00000000-0000-0000-0000-00000000aaaa', 'update'),
  ('00000000-0000-0000-0000-00000000bbbb', 'spaces', '00000000-0000-0000-0000-00000000bbbb', 'update');
insert into public.templates (space_id, name) values ('00000000-0000-0000-0000-00000000aaaa', 'Space A template');
insert into storage.objects (bucket_id, name) values
  ('attachments', '00000000-0000-0000-0000-00000000aaaa/00000000-0000-0000-0000-000000000001/a-receipt.jpg'),
  ('attachments', '00000000-0000-0000-0000-00000000bbbb/00000000-0000-0000-0000-000000000002/b-receipt.jpg');

-- ---------------------------------------------------------------------------
-- Every public table has RLS on and at least one policy
-- ---------------------------------------------------------------------------
select is_empty(
  $$ select tablename from pg_tables where schemaname = 'public' and not rowsecurity $$,
  'every public table has RLS enabled'
);
select is_empty(
  $$ select t.tablename from pg_tables t
     where t.schemaname = 'public'
       and not exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = t.tablename) $$,
  'every public table has at least one policy'
);
select ok(
  exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
          and cmd = 'DELETE' and policyname = 'Editors delete attachments in their space'),
  'attachments has a delete policy (storage blocks SQL deletes, so it is checked by name)'
);

-- ---------------------------------------------------------------------------
-- anon: no access at all
-- ---------------------------------------------------------------------------
set local role anon;
select throws_ok($$ select * from public.spaces $$, '42501', null, 'anon cannot read spaces');
select is_empty($$ select 1 from storage.objects where bucket_id = 'attachments' $$, 'anon sees no attachments');
reset role;

-- ---------------------------------------------------------------------------
-- Owner of space B sees nothing of space A
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000b1", "role": "authenticated"}', true);

select results_eq($$ select id from public.spaces $$,
  $$ values ('00000000-0000-0000-0000-00000000bbbb'::uuid) $$, 'B owner reads only space B');
select results_eq($$ select distinct space_id from public.space_members $$,
  $$ values ('00000000-0000-0000-0000-00000000bbbb'::uuid) $$, 'B owner reads only space B members');
select results_eq($$ select space_id from public.subscriptions $$,
  $$ values ('00000000-0000-0000-0000-00000000bbbb'::uuid) $$, 'B owner reads only space B subscription');
select results_eq($$ select distinct space_id from public.audit_log $$,
  $$ values ('00000000-0000-0000-0000-00000000bbbb'::uuid) $$, 'B owner reads only space B audit log');
select results_eq($$ select id from public.profiles $$,
  $$ values ('00000000-0000-0000-0000-0000000000b1'::uuid) $$, 'B owner reads only their own profile');
select results_eq($$ select public.storage_space_id(name) from storage.objects where bucket_id = 'attachments' $$,
  $$ values ('00000000-0000-0000-0000-00000000bbbb'::uuid) $$, 'B owner lists only space B files');
select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('attachments', '00000000-0000-0000-0000-00000000aaaa/00000000-0000-0000-0000-000000000003/x.jpg') $$,
  '42501', null, 'B owner cannot upload into space A'
);
select is_empty($$ select 1 from public.templates where space_id is not null $$, 'B owner cannot see space A templates');

-- ---------------------------------------------------------------------------
-- Viewer in space A: reads, never writes
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000f1", "role": "authenticated"}', true);

select results_eq($$ select id from public.spaces $$,
  $$ values ('00000000-0000-0000-0000-00000000aaaa'::uuid) $$, 'viewer reads space A');
select results_eq($$ select user_id from public.space_members $$,
  $$ values ('00000000-0000-0000-0000-0000000000f1'::uuid) $$, 'viewer reads only their own membership');
select is(
  (select count(*)::int from public.profiles), 3,
  'viewer reads the profiles of the 3 active people in space A, not suspended or other-space ones'
);
select isnt_empty($$ select 1 from storage.objects where bucket_id = 'attachments' $$, 'viewer can read space A files');
select is_empty($$ update public.spaces set name = 'Hacked' returning id $$, 'viewer cannot rename the space');
select throws_ok(
  $$ insert into public.space_invites (space_id, email, role, token_hash)
     values ('00000000-0000-0000-0000-00000000aaaa', 'x@example.test', 'viewer', 'hash-v') $$,
  '42501', null, 'viewer cannot create invites'
);
select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('attachments', '00000000-0000-0000-0000-00000000aaaa/00000000-0000-0000-0000-000000000004/v.jpg') $$,
  '42501', null, 'viewer cannot upload files'
);
select is_empty(
  $$ update storage.objects set metadata = '{}'::jsonb where bucket_id = 'attachments' returning id $$,
  'viewer cannot change files'
);
select is_empty($$ select 1 from public.audit_log $$, 'viewer cannot read the audit log (owner only)');
select isnt_empty($$ select 1 from public.templates where space_id is not null $$, 'viewer reads space A templates');

-- ---------------------------------------------------------------------------
-- Editor in space A: content writes yes, member / invite / billing changes no
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000e1", "role": "authenticated"}', true);

select lives_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('attachments', '00000000-0000-0000-0000-00000000aaaa/00000000-0000-0000-0000-000000000005/e.jpg') $$,
  'editor uploads a file in space A'
);
select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('attachments', '00000000-0000-0000-0000-00000000bbbb/00000000-0000-0000-0000-000000000006/e.jpg') $$,
  '42501', null, 'editor cannot upload into space B'
);
select throws_ok(
  $$ insert into storage.objects (bucket_id, name) values ('attachments', 'not-a-space/e.jpg') $$,
  '42501', null, 'editor cannot upload outside a space folder'
);
select throws_ok(
  $$ insert into public.space_invites (space_id, email, role, token_hash)
     values ('00000000-0000-0000-0000-00000000aaaa', 'x@example.test', 'viewer', 'hash-e') $$,
  '42501', null, 'editor cannot create invites'
);
select is_empty(
  $$ update public.space_members set role = 'viewer' where user_id = '00000000-0000-0000-0000-0000000000f1' returning user_id $$,
  'editor cannot change members'
);
select throws_ok(
  $$ update public.subscriptions set status = 'active' $$,
  '42501', null, 'editor cannot change the subscription'
);

-- ---------------------------------------------------------------------------
-- Suspended member: sees nothing
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000c1", "role": "authenticated"}', true);

select is_empty($$ select 1 from public.spaces $$, 'suspended member reads no spaces');
select is_empty($$ select 1 from storage.objects where bucket_id = 'attachments' $$, 'suspended member reads no files');

-- ---------------------------------------------------------------------------
-- Owner of space A: manages members and invites, but can't add a second owner or remove themself
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000a1", "role": "authenticated"}', true);

select is((select count(*)::int from public.space_members), 4, 'owner reads all 4 members of space A');
select lives_ok(
  $$ insert into public.space_invites (space_id, email, role, token_hash)
     values ('00000000-0000-0000-0000-00000000aaaa', 'new@example.test', 'editor', 'hash-o') $$,
  'owner creates an invite'
);
select throws_ok(
  $$ insert into public.space_members (space_id, user_id, role)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000b1', 'owner') $$,
  '42501', null, 'owner cannot add a second owner'
);
select is_empty(
  $$ delete from public.space_members where user_id = '00000000-0000-0000-0000-0000000000a1' returning user_id $$,
  'owner cannot remove their own owner membership'
);
select isnt_empty($$ update public.spaces set name = 'Space A renamed' returning id $$, 'owner renames the space');
select throws_ok(
  $$ insert into public.member_access (space_id, user_id, scope)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000b1', 'all') $$,
  '23503', null, 'composite FK refuses access for someone who is not a member of that space'
);

-- ---------------------------------------------------------------------------
-- Subscription ended: reads keep working, writes stop (ENT-3)
-- ---------------------------------------------------------------------------
reset role;
update public.subscriptions set trial_ends_at = now() - interval '1 day'
where space_id = '00000000-0000-0000-0000-00000000aaaa';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000e1", "role": "authenticated"}', true);

select isnt_empty($$ select 1 from storage.objects where bucket_id = 'attachments' $$, 'after the trial ends, files are still readable');
select throws_ok(
  $$ insert into storage.objects (bucket_id, name)
     values ('attachments', '00000000-0000-0000-0000-00000000aaaa/00000000-0000-0000-0000-000000000007/late.jpg') $$,
  '42501', null, 'after the trial ends, uploads are refused'
);

reset role;
select * from finish();
rollback;
