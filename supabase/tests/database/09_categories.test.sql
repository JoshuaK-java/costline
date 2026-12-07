-- CL-127 categories (phase tree) and category_aliases. Made-up data; rolled back.
-- Space A: owner a1, editor e1, viewer v1.  Space B: owner b1.
begin;
select plan(21);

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
insert into public.categories (id, space_id, name) values
  ('00000000-0000-0000-0000-0000000007b1', '00000000-0000-0000-0000-00000000bbbb', 'Bob phase');

select has_table('public', 'categories', 'categories exists');
select has_table('public', 'category_aliases', 'category_aliases exists');

-- Owner of space A ----------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000a1", "role": "authenticated"}', true);

select lives_ok(
  $$ insert into public.categories (id, space_id, name)
     values ('00000000-0000-0000-0000-0000000007a1', '00000000-0000-0000-0000-00000000aaaa', 'Structure & shell') $$,
  'the owner creates a phase'
);
select lives_ok(
  $$ insert into public.categories (id, space_id, parent_id, name)
     values ('00000000-0000-0000-0000-0000000007a2', '00000000-0000-0000-0000-00000000aaaa',
             '00000000-0000-0000-0000-0000000007a1', 'Framing') $$,
  'the owner creates a category under the phase'
);
select results_eq(
  $$ select kind, stream, default_work_type is null from public.categories
     where id = '00000000-0000-0000-0000-0000000007a2' $$,
  $$ values ('expense'::text, 'build'::text, true) $$,
  'a new category is expense / build with no default work type'
);
select throws_ok(
  $$ insert into public.categories (space_id, parent_id, name)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000007a1', 'framing') $$,
  '23505', null, 'the same name in any case is refused in the same space'
);
select throws_ok(
  $$ insert into public.categories (space_id, parent_id, name)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000007a2', 'Studs') $$,
  '23514', null, 'a category under a category is refused (one level)'
);
select throws_ok(
  $$ update public.categories set parent_id = '00000000-0000-0000-0000-0000000007a2'
     where id = '00000000-0000-0000-0000-0000000007a1' $$,
  '23514', null, 'a phase with categories cannot be moved under another category'
);
select lives_ok(
  $$ update public.categories set default_work_type = 'labor_material'
     where id = '00000000-0000-0000-0000-0000000007a2' $$,
  'default_work_type accepts labor_material'
);
select throws_ok(
  $$ update public.categories set default_work_type = 'equipment'
     where id = '00000000-0000-0000-0000-0000000007a2' $$,
  '23514', null, 'default_work_type refuses other values'
);
select throws_ok(
  $$ insert into public.categories (space_id, parent_id, name)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000007b1', 'Cross') $$,
  '23503', null, 'the composite FK refuses a phase from another space'
);
select lives_ok(
  $$ insert into public.category_aliases (space_id, category_id, alias)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000007a2', 'Rough framing') $$,
  'the owner adds an alias'
);
select throws_ok(
  $$ insert into public.category_aliases (space_id, category_id, alias)
     values ('00000000-0000-0000-0000-00000000aaaa', '00000000-0000-0000-0000-0000000007a2', 'ROUGH FRAMING') $$,
  '23505', null, 'aliases are unique per space, ignoring case'
);
select isnt_empty(
  $$ select 1 from public.audit_log where entity = 'categories' and entity_id = '00000000-0000-0000-0000-0000000007a2'
       and actor_id = '00000000-0000-0000-0000-0000000000a1' $$,
  'category changes are written to the audit log'
);
select lives_ok(
  $$ update public.spaces set catch_all_category_id = '00000000-0000-0000-0000-0000000007a2'
     where id = '00000000-0000-0000-0000-00000000aaaa' $$,
  'the space''s catch-all can point at one of its categories'
);

-- Editor and viewer: read only -----------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000e1", "role": "authenticated"}', true);
select throws_ok(
  $$ insert into public.categories (space_id, name) values ('00000000-0000-0000-0000-00000000aaaa', 'Editor phase') $$,
  '42501', null, 'an editor cannot create a phase'
);
select is_empty(
  $$ update public.categories set name = 'Editor rename' returning id $$,
  'an editor cannot rename categories'
);
select is_empty(
  $$ delete from public.category_aliases returning id $$,
  'an editor cannot delete aliases'
);
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000f1", "role": "authenticated"}', true);
select is_empty(
  $$ delete from public.categories returning id $$,
  'a viewer cannot delete categories'
);

-- Same name in another space is fine ---------------------------------------------------------------
reset role;
select lives_ok(
  $$ insert into public.categories (space_id, name) values ('00000000-0000-0000-0000-00000000bbbb', 'Framing') $$,
  'the same name is allowed in another space'
);
select throws_ok(
  $$ update public.spaces set catch_all_category_id = '00000000-0000-0000-0000-0000000007a2'
     where id = '00000000-0000-0000-0000-00000000bbbb' $$,
  '23503', null, 'a space''s catch-all cannot point at another space''s category'
);

select * from finish();
rollback;
