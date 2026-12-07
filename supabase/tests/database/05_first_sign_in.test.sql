-- CL-88 AUTH-3: first sign-in creates profile, own space, owner membership and a 14-day trial.
-- Made-up users only; rolled back.
begin;
select plan(14);

select has_trigger('auth', 'users', 'on_auth_user_created', 'auth.users has the first-sign-in trigger');
select isnt_empty($$ select 1 from public.plans where id = 'trial' $$, 'the trial plan exists');

-- A brand-new Google user (Google sends full_name and avatar_url / picture) ----------------------
insert into auth.users (id, email, raw_user_meta_data) values (
  '00000000-0000-0000-0000-0000000000d1', 'new-user@example.test',
  '{"full_name": "Sample Person", "avatar_url": "https://example.test/avatar.png"}'
);

select results_eq(
  $$ select display_name, avatar_url, trial_used_at is not null
     from public.profiles where id = '00000000-0000-0000-0000-0000000000d1' $$,
  $$ values ('Sample Person'::text, 'https://example.test/avatar.png'::text, true) $$,
  'exactly one profile, with the name and picture from the provider and the trial marked as used'
);
select is(
  (select count(*)::int from public.spaces where owner_id = '00000000-0000-0000-0000-0000000000d1'),
  1, 'exactly one space, owned by the new user'
);
select results_eq(
  $$ select s.name, s.currency from public.spaces s where s.owner_id = '00000000-0000-0000-0000-0000000000d1' $$,
  $$ values ('My space'::text, 'USD'::text) $$,
  'the space is called "My space", in USD'
);
select results_eq(
  $$ select m.role, m.status from public.space_members m
     join public.spaces s on s.id = m.space_id
     where s.owner_id = '00000000-0000-0000-0000-0000000000d1' $$,
  $$ values ('owner'::text, 'active'::text) $$,
  'exactly one membership: the new user as active owner'
);
select results_eq(
  $$ select sub.plan_id, sub.status, sub.provider, sub.trial_ends_at = now() + interval '14 days'
     from public.subscriptions sub
     join public.spaces s on s.id = sub.space_id
     where s.owner_id = '00000000-0000-0000-0000-0000000000d1' $$,
  $$ values ('trial'::text, 'trialing'::text, 'none'::text, true) $$,
  'exactly one subscription: trial, trialing, ending in 14 days'
);

-- The new user can use their space straight away (RLS) -------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000d1", "role": "authenticated"}', true);
select results_eq($$ select name from public.spaces $$, $$ values ('My space'::text) $$, 'the new user sees their space');
select ok(
  (select public.can_edit_space(id) from public.spaces),
  'the new user can add content to their space during the trial'
);
reset role;

-- Signing in again creates nothing new --------------------------------------------------------------
update auth.users set last_sign_in_at = now(), raw_user_meta_data = raw_user_meta_data || '{"full_name": "Renamed"}'
where id = '00000000-0000-0000-0000-0000000000d1';
select is(
  (select count(*)::int from public.spaces where owner_id = '00000000-0000-0000-0000-0000000000d1'),
  1, 'signing in again creates no second space'
);
select is(
  (select count(*)::int from public.subscriptions s join public.spaces sp on sp.id = s.space_id
   where sp.owner_id = '00000000-0000-0000-0000-0000000000d1'),
  1, 'signing in again creates no second subscription'
);

-- Other providers / missing metadata still work --------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000d2', 'name-only@example.test', '{"name": "Only Name", "picture": "https://example.test/p.png"}'),
  ('00000000-0000-0000-0000-0000000000d3', 'no-meta@example.test', null);

select results_eq(
  $$ select display_name, avatar_url from public.profiles where id = '00000000-0000-0000-0000-0000000000d2' $$,
  $$ values ('Only Name'::text, 'https://example.test/p.png'::text) $$,
  'falls back to "name" and "picture"'
);
select results_eq(
  $$ select display_name is null, (select count(*)::int from public.spaces where owner_id = p.id)
     from public.profiles p where p.id = '00000000-0000-0000-0000-0000000000d3' $$,
  $$ values (true, 1) $$,
  'a user without metadata still gets a profile and a space'
);

select throws_ok(
  $$ select public.handle_new_user() $$,
  null, null, 'handle_new_user() cannot be called directly'
);

select * from finish();
rollback;
