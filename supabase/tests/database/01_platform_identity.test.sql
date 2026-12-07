-- CL-80 Platform identity tables: structure, constraints, updated_at trigger, cascade.
-- Uses made-up users only. Everything runs inside a transaction and is rolled back.
begin;
select plan(31);

-- Tables exist, with RLS enabled ------------------------------------------------
select has_table('public', 'profiles', 'profiles exists');
select has_table('public', 'spaces', 'spaces exists');
select has_table('public', 'space_members', 'space_members exists');
select has_table('public', 'space_invites', 'space_invites exists');
select has_table('public', 'member_access', 'member_access exists');
select has_table('public', 'ownership_transfers', 'ownership_transfers exists');

select ok(relrowsecurity, format('RLS enabled on %s', relname))
from pg_class
where oid in (
  'public.profiles'::regclass,
  'public.spaces'::regclass,
  'public.space_members'::regclass,
  'public.space_invites'::regclass,
  'public.member_access'::regclass,
  'public.ownership_transfers'::regclass
)
order by relname;

-- Tokens are stored hashed only ---------------------------------------------------
select has_column('public', 'space_invites', 'token_hash', 'space_invites stores token_hash');
select hasnt_column('public', 'space_invites', 'token', 'space_invites has no raw token column');
select has_column('public', 'ownership_transfers', 'token_hash', 'ownership_transfers stores token_hash');
select hasnt_column('public', 'ownership_transfers', 'token', 'ownership_transfers has no raw token column');

-- Sample data ---------------------------------------------------------------------
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'alice@example.test'),
  ('00000000-0000-0000-0000-0000000000b2', 'bob@example.test');
insert into public.profiles (id, display_name) values
  ('00000000-0000-0000-0000-0000000000a1', 'Alice Sample'),
  ('00000000-0000-0000-0000-0000000000b2', 'Bob Sample')
on conflict (id) do update set display_name = excluded.display_name;
-- Since CL-88, a new auth user also gets their own "My space" (first-sign-in trigger). These
-- tests build their own spaces, so remove the automatic ones.
delete from public.spaces where name = 'My space';
insert into public.spaces (id, name, owner_id, created_at, updated_at) values
  ('00000000-0000-0000-0000-00000000aaaa', 'Sample space', '00000000-0000-0000-0000-0000000000a1',
   '2026-01-01', '2026-01-01');
insert into public.space_members (space_id, user_id, role, created_at, updated_at) values
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000a1', 'owner',
   '2026-01-01', '2026-01-01');

-- Role / status checks --------------------------------------------------------------
select throws_ok(
  $$ insert into public.space_members (space_id, user_id, role)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000b2', 'admin') $$,
  '23514', null, 'space_members refuses an unknown role'
);
select throws_ok(
  $$ insert into public.space_members (space_id, user_id, role, status)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000b2', 'viewer', 'banned') $$,
  '23514', null, 'space_members refuses an unknown status'
);
select throws_ok(
  $$ insert into public.space_members (space_id, user_id, role)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000b2', 'owner') $$,
  '23505', null, 'a space can have only one owner'
);
select lives_ok(
  $$ insert into public.space_members (space_id, user_id, role)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000b2', 'editor') $$,
  'an editor can be added'
);

-- member_access: exactly the column matching the scope ------------------------------
select throws_ok(
  $$ insert into public.member_access (space_id, user_id, scope, project_id)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000b2', 'all',
             gen_random_uuid()) $$,
  '23514', null, 'member_access scope all refuses a project_id'
);
select throws_ok(
  $$ insert into public.member_access (space_id, user_id, scope)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000b2', 'project') $$,
  '23514', null, 'member_access scope project needs a project_id'
);
select lives_ok(
  $$ insert into public.member_access (space_id, user_id, scope)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000b2', 'all') $$,
  'member_access scope all is accepted'
);

-- Invites and transfers ---------------------------------------------------------------
select lives_ok(
  $$ insert into public.space_invites (space_id, email, role, token_hash, created_at, updated_at)
     values ('00000000-0000-0000-0000-00000000aaaa', 'carol@example.test', 'viewer', 'hash-1',
             '2026-01-01', '2026-01-01') $$,
  'an invite can be created'
);
select throws_ok(
  $$ insert into public.space_invites (space_id, email, role, token_hash)
     values ('00000000-0000-0000-0000-00000000aaaa', 'dave@example.test', 'owner', 'hash-2') $$,
  '23514', null, 'invites cannot grant the owner role'
);
select lives_ok(
  $$ insert into public.ownership_transfers (space_id, from_user, to_email, token_hash, previous_owner_role)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000a1',
             'bob@example.test', 'hash-3', 'editor') $$,
  'an ownership transfer can be started'
);
select throws_ok(
  $$ insert into public.ownership_transfers (space_id, from_user, to_email, token_hash, previous_owner_role)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000a1',
             'bob@example.test', 'hash-4', 'viewer') $$,
  '23505', null, 'only one pending ownership transfer per space'
);

-- updated_at trigger ---------------------------------------------------------------------
update public.spaces set name = 'Renamed space' where id = '00000000-0000-0000-0000-00000000aaaa';
select ok(
  (select updated_at > '2026-01-01' from public.spaces where id = '00000000-0000-0000-0000-00000000aaaa'),
  'spaces.updated_at changes on update'
);
update public.space_members set status = 'suspended'
where user_id = '00000000-0000-0000-0000-0000000000a1';
select ok(
  (select updated_at > '2026-01-01' from public.space_members where user_id = '00000000-0000-0000-0000-0000000000a1'),
  'space_members.updated_at changes on update'
);
update public.space_invites set status = 'cancelled' where token_hash = 'hash-1';
select ok(
  (select updated_at > '2026-01-01' from public.space_invites where token_hash = 'hash-1'),
  'space_invites.updated_at changes on update'
);

-- Deleting an auth user deletes their profile --------------------------------------------
delete from public.space_members where user_id = '00000000-0000-0000-0000-0000000000b2';
delete from auth.users where id = '00000000-0000-0000-0000-0000000000b2';
select is_empty(
  $$ select 1 from public.profiles where id = '00000000-0000-0000-0000-0000000000b2' $$,
  'profile is deleted with its auth user'
);

select * from finish();
rollback;
