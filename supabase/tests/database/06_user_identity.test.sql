-- CL-89 AUTH-4: users are identified by account id (auth.users.id), never by email.
-- Made-up user only; rolled back.
begin;
select plan(6);

-- Schema rules ---------------------------------------------------------------------------------
-- Every column that points at a person is a uuid.
select is_empty(
  $$ select (table_name::text || '.' || column_name::text) collate "default"
     from information_schema.columns
     where table_schema = 'public'
       and (column_name in ('owner_id', 'user_id', 'actor_id', 'from_user', 'to_user')
            or column_name like '%\_by')
       and data_type <> 'uuid' $$,
  'every column that refers to a user is a uuid'
);

-- No foreign key, primary key or unique constraint uses an email column.
select is_empty(
  $$ select con.conrelid::regclass::text || ' ' || con.conname
     from pg_constraint con
     join pg_attribute a on a.attrelid = con.conrelid and a.attnum = any (con.conkey)
     where con.connamespace = 'public'::regnamespace
       and con.contype in ('f', 'p', 'u')
       and a.attname ilike '%email%' $$,
  'no key or foreign key is built on an email column'
);

-- The only email columns are contact addresses for invites and ownership transfers.
select results_eq(
  $$ select (table_name::text || '.' || column_name::text) collate "default"
     from information_schema.columns
     where table_schema = 'public' and column_name ilike '%email%'
     order by 1 $$,
  $$ values ('ownership_transfers.to_email'::text), ('space_invites.email'::text) $$,
  'email appears only as the address an invite or transfer was sent to'
);

-- Behaviour: an email change keeps the same account and data ------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000e9', 'before@example.test', '{"full_name": "Email Changer"}');

update auth.users set email = 'after@example.test', last_sign_in_at = now()
where id = '00000000-0000-0000-0000-0000000000e9';

select is(
  (select count(*)::int from public.spaces where owner_id = '00000000-0000-0000-0000-0000000000e9'),
  1, 'after an email change the user still has exactly one space'
);

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub": "00000000-0000-0000-0000-0000000000e9", "email": "after@example.test", "role": "authenticated"}', true);

select results_eq(
  $$ select s.name from public.spaces s $$,
  $$ values ('My space'::text) $$,
  'signed in with the new email, the user sees the same space (RLS uses the id, not the email)'
);
select results_eq(
  $$ select display_name from public.profiles where id = '00000000-0000-0000-0000-0000000000e9' $$,
  $$ values ('Email Changer'::text) $$,
  'and the same profile'
);

reset role;
select * from finish();
rollback;
