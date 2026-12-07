-- CL-126 projects, project_groups, project_tags. Made-up data; rolled back.
-- Space A: owner a1, editor e1, viewer v1.  Space B: owner b1.
begin;
select plan(19);

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner-a@example.test'),
  ('00000000-0000-0000-0000-0000000000e1', 'editor-a@example.test'),
  ('00000000-0000-0000-0000-0000000000f1', 'viewer-a@example.test'),
  ('00000000-0000-0000-0000-0000000000b1', 'owner-b@example.test');
delete from public.spaces where name = 'My space';
insert into public.spaces (id, name, owner_id) values
  ('00000000-0000-0000-0000-00000000aaaa', 'Space A', '00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-00000000bbbb', 'Space B', '00000000-0000-0000-0000-0000000000b1');
insert into public.space_members (space_id, user_id, role) values
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000a1', 'owner'),
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000e1', 'editor'),
  ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000f1', 'viewer'),
  ('00000000-0000-0000-0000-00000000bbbb', '00000000-0000-0000-0000-0000000000b1', 'owner');
insert into public.subscriptions (space_id, plan_id, status, trial_ends_at) values
  ('00000000-0000-0000-0000-00000000aaaa', 'trial', 'trialing', now() + interval '14 days'),
  ('00000000-0000-0000-0000-00000000bbbb', 'trial', 'trialing', now() + interval '14 days');
insert into public.project_groups (id, space_id, name) values
  ('00000000-0000-0000-0000-0000000006b1', '00000000-0000-0000-0000-00000000bbbb', 'Bob group');

select has_table('public', 'projects', 'projects exists');
select has_table('public', 'project_groups', 'project_groups exists');
select has_table('public', 'project_tags', 'project_tags exists');

-- Owner of space A ----------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000a1", "role": "authenticated"}', true);

select lives_ok(
  $$ insert into public.projects (id, space_id, name)
     values ('00000000-0000-0000-0000-0000000001a1', '00000000-0000-0000-0000-00000000aaaa', 'Sample House') $$,
  'the owner creates a project with only a name'
);
select results_eq(
  $$ select status, type, parent_id is null from public.projects where id = '00000000-0000-0000-0000-0000000001a1' $$,
  $$ values ('active'::text, 'construction'::text, true) $$,
  'a new project is active, construction, with no parent'
);
select throws_ok(
  $$ update public.projects set status = 'demolished' where id = '00000000-0000-0000-0000-0000000001a1' $$,
  '23514', null, 'an unknown status is refused'
);
select throws_ok(
  $$ insert into public.projects (space_id, name, parent_id)
     values ('00000000-0000-0000-0000-00000000aaaa', 'Part', '00000000-0000-0000-0000-0000000001a1') $$,
  '23514', null, 'parent_id stays null in Release 1'
);
select throws_ok(
  $$ insert into public.projects (space_id, name) values ('00000000-0000-0000-0000-00000000aaaa', 'sample house') $$,
  '23505', null, 'project names are unique per space, ignoring case'
);
select lives_ok(
  $$ insert into public.project_groups (id, space_id, name)
     values ('00000000-0000-0000-0000-0000000006a1', '00000000-0000-0000-0000-00000000aaaa', 'Spec homes') $$,
  'the owner creates a group'
);
select lives_ok(
  $$ update public.projects set group_id = '00000000-0000-0000-0000-0000000006a1'
     where id = '00000000-0000-0000-0000-0000000001a1' $$,
  'the owner puts the project in a group of the same space'
);
select throws_ok(
  $$ update public.projects set group_id = '00000000-0000-0000-0000-0000000006b1'
     where id = '00000000-0000-0000-0000-0000000001a1' $$,
  '23503', null, 'the composite FK refuses a group from another space'
);
select isnt_empty(
  $$ select 1 from public.audit_log where entity = 'projects' and entity_id = '00000000-0000-0000-0000-0000000001a1'
       and actor_id = '00000000-0000-0000-0000-0000000000a1' $$,
  'project changes are written to the audit log'
);

-- Editor: edits projects and tags, can't create projects or manage groups ----------------------------
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000e1", "role": "authenticated"}', true);
select isnt_empty(
  $$ update public.projects set address = '1 Sample Street' where id = '00000000-0000-0000-0000-0000000001a1' returning id $$,
  'an editor edits a project'
);
select lives_ok(
  $$ insert into public.project_tags (space_id, project_id, tag)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000001a1', 'spec') $$,
  'an editor tags a project'
);
select throws_ok(
  $$ insert into public.projects (space_id, name) values ('00000000-0000-0000-0000-00000000aaaa', 'Editor house') $$,
  '42501', null, 'an editor cannot create a project (owner only)'
);
select throws_ok(
  $$ insert into public.project_groups (space_id, name) values ('00000000-0000-0000-0000-00000000aaaa', 'Editor group') $$,
  '42501', null, 'an editor cannot create a group (owner only)'
);

-- Viewer: read only ------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000f1", "role": "authenticated"}', true);
select is_empty(
  $$ update public.projects set name = 'Viewer edit' returning id $$,
  'a viewer cannot edit projects'
);
select throws_ok(
  $$ insert into public.project_tags (space_id, project_id, tag)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000001a1', 'viewer') $$,
  '42501', null, 'a viewer cannot tag projects'
);

-- member_access now points at real groups / projects -----------------------------------------------------
reset role;
select throws_ok(
  $$ insert into public.member_access (space_id, user_id, scope, project_id)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000000e1', 'project', gen_random_uuid()) $$,
  '23503', null, 'member_access can only point at an existing project of the same space'
);

select * from finish();
rollback;
