-- CL-84 Audit log trigger. Made-up users only; rolled back.
-- Space A: owner a1, editor e1.  Space B: owner b1.  f1 joins space A during the test.
begin;
select plan(16);

select has_function('public', 'audit_row', 'audit_row() exists');
select trigger_is('public', 'space_members', 'audit', 'public', 'audit_row', 'space_members is audited');

-- Sample data (as the table owner) -----------------------------------------------------
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner-a@example.test'),
  ('00000000-0000-0000-0000-0000000000e1', 'editor-a@example.test'),
  ('00000000-0000-0000-0000-0000000000f1', 'viewer-a@example.test'),
  ('00000000-0000-0000-0000-0000000000b1', 'owner-b@example.test');
insert into public.profiles (id, display_name) values
  ('00000000-0000-0000-0000-0000000000a1', 'Owner A'),
  ('00000000-0000-0000-0000-0000000000e1', 'Editor A'),
  ('00000000-0000-0000-0000-0000000000f1', 'Viewer A'),
  ('00000000-0000-0000-0000-0000000000b1', 'Owner B')
on conflict (id) do update set display_name = excluded.display_name;
-- Since CL-88, a new auth user also gets their own "My space" (first-sign-in trigger). These
-- tests build their own spaces, so remove the automatic ones.
delete from public.spaces where name = 'My space';
insert into public.spaces (id, name, owner_id) values
  ('00000000-0000-0000-0000-00000000aaaa', 'Space A', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000bbbb', 'Space B', '00000000-0000-0000-0000-0000000000b1');
insert into public.space_members (space_id, user_id, role) values
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000a1', 'owner'),
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000e1', 'editor'),
  ('00000000-0000-0000-0000-00000000bbbb', '00000000-0000-0000-0000-0000000000b1', 'owner');

-- Touching only updated_at writes nothing ------------------------------------------------
update public.space_members set updated_at = now()
where user_id = '00000000-0000-0000-0000-0000000000e1';
select is_empty(
  $$ select 1 from public.audit_log where action = 'update' $$,
  'an update that changes nothing but updated_at writes no audit entry'
);

-- Acting as the owner of space A ------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000a1", "role": "authenticated"}', true);

update public.space_members set role = 'viewer'
where space_id = '00000000-0000-0000-0000-00000000aaaa' and user_id = '00000000-0000-0000-0000-0000000000e1';

select results_eq(
  $$ select actor_id, entity, entity_id, action, old ->> 'role', new ->> 'role'
     from public.audit_log
     where action = 'update' and entity_id = '00000000-0000-0000-0000-0000000000e1' $$,
  $$ values ('00000000-0000-0000-0000-0000000000a1'::uuid, 'space_members'::text,
             '00000000-0000-0000-0000-0000000000e1'::uuid, 'update'::text, 'editor'::text, 'viewer'::text) $$,
  'update writes one entry with the actor, entity, old and new values'
);

insert into public.space_members (space_id, user_id, role)
values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000f1', 'viewer');

select results_eq(
  $$ select action, old is null, new ->> 'role', new ->> 'space_id'
     from public.audit_log where entity_id = '00000000-0000-0000-0000-0000000000f1' $$,
  $$ values ('insert'::text, true, 'viewer'::text, '00000000-0000-0000-0000-00000000aaaa'::text) $$,
  'insert writes an entry with the full new row'
);

delete from public.space_members
where space_id = '00000000-0000-0000-0000-00000000aaaa' and user_id = '00000000-0000-0000-0000-0000000000f1';

select results_eq(
  $$ select action, new is null, old ->> 'user_id'
     from public.audit_log where entity_id = '00000000-0000-0000-0000-0000000000f1' and action = 'delete' $$,
  $$ values ('delete'::text, true, '00000000-0000-0000-0000-0000000000f1'::text) $$,
  'delete writes an entry with the full old row'
);

select isnt_empty($$ select 1 from public.audit_log $$, 'the owner reads their space''s audit log');
select is_empty(
  $$ select 1 from public.audit_log where space_id <> '00000000-0000-0000-0000-00000000aaaa' $$,
  'the owner of space A sees no entries from space B'
);

-- Users can't write the log directly ------------------------------------------------------------
select throws_ok(
  $$ insert into public.audit_log (space_id, entity, action)
     values ('00000000-0000-0000-0000-00000000aaaa', 'spaces', 'update') $$,
  '42501', null, 'a signed-in user cannot insert audit entries'
);
select throws_ok($$ update public.audit_log set action = 'merge' $$, '42501', null, 'a signed-in user cannot update audit entries');
select throws_ok($$ delete from public.audit_log $$, '42501', null, 'a signed-in user cannot delete audit entries');
select throws_ok(
  $$ select public.audit_row() $$,
  '42501', null, 'a signed-in user cannot call audit_row() directly'
);

-- Space B's owner sees nothing of space A -------------------------------------------------------
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000b1", "role": "authenticated"}', true);
select is_empty(
  $$ select 1 from public.audit_log where space_id = '00000000-0000-0000-0000-00000000aaaa' $$,
  'the owner of space B reads no entries from space A'
);

-- Deleting a whole space still works (cascaded member deletes aren't logged) ---------------------
reset role;
select lives_ok(
  $$ delete from public.spaces where id = '00000000-0000-0000-0000-00000000bbbb' $$,
  'a space with audited members can be deleted'
);
select is_empty(
  $$ select 1 from public.audit_log where space_id = '00000000-0000-0000-0000-00000000bbbb' $$,
  'its audit entries go with it'
);
select is(
  (select count(*)::int from public.audit_log where space_id = '00000000-0000-0000-0000-00000000aaaa'
     and entity = 'space_members' and actor_id is null and action = 'insert'),
  2,
  'rows inserted by the system (no signed-in user) are logged with an empty actor'
);

select * from finish();
rollback;
