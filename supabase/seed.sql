-- Local/dev seed data. Runs on `supabase db reset`. NEVER contains real personal data.
-- Sections are added as tables are created:
--   1. plans, features, plan_features   (Sprint 02/03, ENT-4) -> reference data lives in migrations
--                                        (trial plan: CL-88; the rest: CL-96)
--   2. templates + template_categories  (Sprint 03, starter template)
--   3. test users / test space          (Sprint 02, AUTH-3)  <- below
--   4. sample project + ~50 receipts    (Sprint 03+)

-- ---------------------------------------------------------------------------
-- 3. Test users (AUTH-3, CL-88)
-- Fixed UUIDs and made-up emails (.test can never reach a real person), so they survive every
-- db reset. Inserting into auth.users fires the first-sign-in trigger, which gives each user a
-- profile, their own "My space" and a 14-day trial, exactly like a real first sign-in.
-- They can't sign in locally (email sign-in is off, CL-48); database tests use JWT claims instead.
-- ---------------------------------------------------------------------------
insert into auth.users (
  id, instance_id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
  created_at, updated_at
) values
  ('00000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated',
   'authenticated', 'owner@example.test', now(), '{"provider": "google", "providers": ["google"]}',
   '{"full_name": "Olivia Owner"}', now(), now()),
  ('00000000-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated',
   'authenticated', 'editor@example.test', now(), '{"provider": "google", "providers": ["google"]}',
   '{"full_name": "Eddie Editor"}', now(), now()),
  ('00000000-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated',
   'authenticated', 'viewer@example.test', now(), '{"provider": "google", "providers": ["google"]}',
   '{"full_name": "Vera Viewer"}', now(), now());

-- The owner's space is the shared test space: name it, and add the editor and viewer to it.
update public.spaces
set name = 'Sample Build', time_zone = 'America/Los_Angeles'
where owner_id = '00000000-0000-4000-8000-000000000001';

insert into public.space_members (space_id, user_id, role, status, created_by)
select s.id, u.user_id, u.role, 'active', s.owner_id
from public.spaces s
cross join (values
  ('00000000-0000-4000-8000-000000000002'::uuid, 'editor'),
  ('00000000-0000-4000-8000-000000000003'::uuid, 'viewer')
) as u (user_id, role)
where s.owner_id = '00000000-0000-4000-8000-000000000001';
