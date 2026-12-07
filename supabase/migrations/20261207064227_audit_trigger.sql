-- CL-84 Audit log trigger: who changed what, when, and what it was before (RCP-4, MEM-9, CAT-6).
-- One generic trigger function, attached to every audited table. Writes to the insert-only
-- audit_log (CL-81) as the table owner (security definer); users can't write the log themselves.
--
-- Audited now: space_members. Attach the same trigger to each of these as it is created
-- (Sprint 03+): transactions, allocations, attachments, categories, counterparties,
-- saved_views, and import runs. Checklist in docs/database.md → Audit log.

create or replace function public.audit_row()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row jsonb := to_jsonb(coalesce(new, old));
  v_space uuid := (v_row ->> 'space_id')::uuid;
  v_old jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  v_new jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
begin
  -- Nothing really changed (e.g. only updated_at was touched): no entry.
  if tg_op = 'UPDATE'
     and (v_old - array['updated_at', 'updated_by']) = (v_new - array['updated_at', 'updated_by']) then
    return null;
  end if;

  -- The whole space is being deleted (rows removed by the cascade): there is no space left to
  -- log against, and the audit rows go with it anyway.
  if not exists (select 1 from public.spaces s where s.id = v_space) then
    return null;
  end if;

  insert into public.audit_log (space_id, actor_id, entity, entity_id, action, old, new)
  values (
    v_space,
    (select auth.uid()),
    tg_table_name,
    -- Tables keyed by id; space_members is keyed by (space_id, user_id).
    coalesce(v_row ->> 'id', v_row ->> 'user_id')::uuid,
    lower(tg_op),
    v_old,
    v_new
  );

  return null; -- after trigger: the return value is ignored
end;
$$;

comment on function public.audit_row() is
  'After insert/update/delete trigger: writes one audit_log row (actor = auth.uid(), old/new as jsonb).';

-- Only triggers call it.
revoke execute on function public.audit_row() from public, anon, authenticated;

create trigger audit
  after insert or update or delete on public.space_members
  for each row execute function public.audit_row();
