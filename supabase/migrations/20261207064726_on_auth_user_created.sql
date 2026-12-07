-- CL-88 AUTH-3: first sign-in creates a profile, the user's own space and a 14-day trial.
-- Runs as a trigger on auth.users (after insert), i.e. once per new account, in the same
-- transaction as the sign-up. If it fails, the sign-up fails, so it stays small and is tested.
-- Provider-neutral: reads the name and picture Google sends (Apple later, CL-87).

-- ---------------------------------------------------------------------------
-- The trial plan must exist before anyone signs up. Reference data for every environment, so it
-- lives in a migration. CL-96 adds the other plans, the feature keys and plan_features
-- (insert … on conflict do update), so this row is only created if missing.
-- ---------------------------------------------------------------------------
insert into public.plans (id, name, price_monthly, price_yearly, active)
values ('trial', 'Trial', null, null, true)
on conflict (id) do nothing;

-- ---------------------------------------------------------------------------
-- One trial per person (MEM-6d): remembered on the profile, so a second space never gets a new
-- trial.
-- ---------------------------------------------------------------------------
alter table public.profiles add column trial_used_at timestamptz;

comment on column public.profiles.trial_used_at is
  'When this person''s one free trial started (MEM-6d). Set by handle_new_user(); null = not used.';

-- ---------------------------------------------------------------------------
-- handle_new_user()
-- ---------------------------------------------------------------------------
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  v_space uuid;
begin
  -- Already set up (e.g. the row was re-inserted by a restore): do nothing.
  if exists (select 1 from public.profiles p where p.id = new.id) then
    return new;
  end if;

  insert into public.profiles (id, display_name, avatar_url, trial_used_at)
  values (
    new.id,
    nullif(trim(coalesce(v_meta ->> 'full_name', v_meta ->> 'name')), ''),
    nullif(trim(coalesce(v_meta ->> 'avatar_url', v_meta ->> 'picture')), ''),
    now()
  );

  -- The Welcome screen (CL-170) lets the owner rename it.
  insert into public.spaces (name, owner_id, currency, created_by)
  values ('My space', new.id, 'USD', new.id)
  returning id into v_space;

  insert into public.space_members (space_id, user_id, role, status, created_by)
  values (v_space, new.id, 'owner', 'active', new.id);

  insert into public.subscriptions (space_id, plan_id, status, trial_ends_at, provider, created_by)
  values (v_space, 'trial', 'trialing', now() + interval '14 days', 'none', new.id);

  return new;
end;
$$;

comment on function public.handle_new_user() is
  'After insert on auth.users: profile, own space (owner), 14-day trial subscription (AUTH-3).';

-- Only the trigger calls it.
revoke execute on function public.handle_new_user() from public, anon, authenticated;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();
