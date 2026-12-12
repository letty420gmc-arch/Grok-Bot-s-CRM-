-- =============================================================================
-- MANUAL, OWNER-ONLY — NOT A MIGRATION. NEVER RUN AUTOMATICALLY.
-- Removes Letty's CRM account (Marvin's instruction, 14 Nov 2026 21:42).
-- Marvin picks ONE option, types CONFIRM in his own chat for this exact step,
-- and only then is it run against production:
--
--   psql "$DB_URL" -v choice=keep_history   -f supabase/manual/remove_letty_account.sql
--   psql "$DB_URL" -v choice=erase_history  -f supabase/manual/remove_letty_account.sql
--
-- Option A  keep_history : every row Letty authored or decided stays, re-attributed
--                          to a tombstone agent 'former_agent' (inactive, no login).
--                          Audit trail intact, Letty's name gone.
-- Option B  erase_history: Letty's attribution columns are set to NULL where the
--                          column allows it (rows themselves stay: leads, drafts and
--                          batches are business records); activity_log and
--                          stage_changes rows she authored are deleted.
-- Both: her agents row and auth link are removed; she can no longer sign in to
-- the CRM. Run the preview block first (choice=preview) and show Marvin the counts.
-- =============================================================================
\set ON_ERROR_STOP on
\if :{?choice}
\else
  \echo 'Set -v choice=preview|keep_history|erase_history'
  \quit
\endif

begin;
create temp table _refs on commit drop as
select c.conrelid::regclass::text as tbl, a.attname as col, not a.attnotnull as nullable
  from pg_constraint c
  join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
 where c.contype = 'f' and c.confrelid = 'public.agents'::regclass;

do $$
declare r record; n bigint; total bigint := 0;
begin
  for r in select * from _refs order by tbl, col loop
    execute format('select count(*) from %s where %I = %L', r.tbl, r.col, 'letty') into n;
    if n > 0 then raise notice '% .% → % row(s) reference letty%', r.tbl, r.col, n,
                         case when r.nullable then '' else ' (NOT NULL)' end; end if;
    total := total + n;
  end loop;
  raise notice 'total references to letty: %', total;
end $$;

\if :{?choice}
select :'choice' = 'preview' as is_preview \gset
\if :is_preview
  \echo 'Preview only: nothing changed.'
  rollback;
  \quit
\endif
\endif

select :'choice' = 'keep_history' as keep \gset
select :'choice' = 'erase_history' as erase \gset
\if :keep
  insert into public.agents (code, name, kind, title, description, active)
  values ('former_agent', 'Former member', 'human', 'Removed account', 'Tombstone for history of a removed account.', false)
  on conflict (code) do nothing;
  do $$
  declare r record;
  begin
    set local session_replication_role = replica;   -- history rewrite: skip workflow triggers
    for r in select * from _refs loop
      execute format('update %s set %I = %L where %I = %L', r.tbl, r.col, 'former_agent', r.col, 'letty');
    end loop;
  end $$;
\elif :erase
  do $$
  declare r record;
  begin
    set local session_replication_role = replica;
    delete from public.activity_log where agent_code = 'letty';
    delete from public.stage_changes where agent_code = 'letty';
    for r in select * from _refs where nullable loop
      execute format('update %s set %I = null where %I = %L', r.tbl, r.col, r.col, 'letty');
    end loop;
    for r in select * from _refs where not nullable loop
      execute format('select 1 from %s where %I = %L limit 1', r.tbl, r.col, 'letty');
      if found then raise exception '%.% is NOT NULL and still references letty: use keep_history instead', r.tbl, r.col; end if;
    end loop;
  end $$;
\else
  \echo 'Unknown choice: nothing changed.'
  rollback;
  \quit
\endif

delete from public.agents where code = 'letty';
commit;
\echo 'Letty''s CRM account removed. Her Supabase auth user (if any) is untouched: Marvin deletes it in Auth → Users.'
