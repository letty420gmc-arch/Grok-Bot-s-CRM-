-- Import past outreach and activity from the Grok Bot account.
--
-- The bots worked for weeks before the CRM existed. Their leads come in through
-- create_leads_bulk; this function brings in what happened to those leads
-- (messages already sent, replies, calls, notes) as history in the activity log.
--
-- It never moves a lead's stage and never creates drafts or approvals: those
-- gates stay with the live flow. Every entry is marked as imported, keeps the
-- time it really happened, and is written once (a repeat upload is skipped).

create index if not exists activity_log_import_hash_idx
  on public.activity_log ((payload->>'import_hash')) where payload->>'import_hash' is not null;

create or replace function public.import_history(
  p_events jsonb,
  p_source text default 'grok_bot',
  p_dry_run boolean default false
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me        text := public.require_agent('hunter', 'jordan', 'quinn', 'dana');
  ev        jsonb;
  i         int := 0;
  v_kind    text;
  v_lead    uuid;
  v_at      timestamptz;
  v_summary text;
  v_hash    text;
  v_status  text;
  v_err     text;
  results   jsonb := '[]';
  n_ok int := 0; n_dup int := 0; n_err int := 0;
begin
  if p_events is null or jsonb_typeof(p_events) <> 'array' then
    raise exception 'p_events must be a JSON array of events' using errcode = '22023';
  end if;
  if jsonb_array_length(p_events) > 200 then
    raise exception 'At most 200 events per call (got %); split the list', jsonb_array_length(p_events)
      using errcode = '22023';
  end if;

  for ev in select * from jsonb_array_elements(p_events) loop
    i := i + 1; v_status := null; v_err := null; v_lead := null;
    begin
      if jsonb_typeof(ev) <> 'object' then
        raise exception 'event must be an object';
      end if;

      v_kind := lower(coalesce(nullif(trim(ev->>'kind'), ''), 'note'));
      if v_kind not in ('sent', 'reply', 'call', 'meeting', 'note', 'research', 'follow_up', 'other') then
        raise exception 'unknown kind "%" (use sent, reply, call, meeting, note, research, follow_up or other)', v_kind;
      end if;

      v_summary := nullif(trim(ev->>'summary'), '');
      if v_summary is null then
        raise exception 'summary is required';
      end if;

      v_at := coalesce((ev->>'occurred_at')::timestamptz, now());
      if v_at > now() + interval '1 day' then
        raise exception 'occurred_at is in the future';
      end if;

      -- Find the lead: id, then SQ code, then source_key, then business name.
      if nullif(ev->>'lead_id', '') is not null then
        select id into v_lead from leads where id = (ev->>'lead_id')::uuid;
      elsif nullif(ev->>'lead_code', '') is not null then
        select id into v_lead from leads
         where ref = nullif(regexp_replace(ev->>'lead_code', '\D', '', 'g'), '')::bigint;
      elsif nullif(ev->>'source_key', '') is not null then
        select id into v_lead from leads where source_key = ev->>'source_key'
         order by created_at limit 1;
      elsif nullif(ev->>'business', '') is not null then
        select l.id into v_lead from leads l join companies c on c.id = l.company_id
         where c.name_norm = public.norm_text(ev->>'business')
         order by l.created_at limit 1;
      end if;
      if v_lead is null and coalesce(ev->>'lead_id', ev->>'lead_code', ev->>'source_key', ev->>'business') is not null then
        raise exception 'lead not found (import the lead with create_leads_bulk first)';
      end if;

      v_hash := md5(concat_ws('|', v_lead, v_kind, v_at, coalesce(ev->>'external_ref', v_summary)));
      if exists (select 1 from activity_log where payload->>'import_hash' = v_hash) then
        v_status := 'already_imported';
        n_dup := n_dup + 1;
      else
        if not p_dry_run then
          insert into activity_log (agent_code, action, entity_type, entity_id, lead_id, summary, payload, created_at)
          values (
            case when me in ('letty', 'top_g') then coalesce(nullif(ev->>'agent', ''), me) else me end,
            'import_' || v_kind, 'lead', v_lead, v_lead,
            left(v_summary, 1000),
            jsonb_strip_nulls(jsonb_build_object(
              'imported', true, 'import_source', p_source, 'imported_by', me, 'imported_at', now(),
              'import_hash', v_hash, 'occurred_at', v_at,
              'channel', ev->>'channel', 'recipient', ev->>'recipient', 'subject', ev->>'subject',
              'body', left(ev->>'body', 20000), 'outcome', ev->>'outcome',
              'external_ref', ev->>'external_ref', 'thread_url', ev->>'thread_url')),
            v_at);
        end if;
        v_status := 'imported';
        n_ok := n_ok + 1;
      end if;
    exception when others then
      v_status := 'error'; v_err := sqlerrm; n_err := n_err + 1;
    end;
    results := results || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'row', i, 'status', v_status, 'lead_id', v_lead, 'error', v_err)));
  end loop;

  -- Only letty and top_g may file an event under another agent's name; an
  -- unknown agent fails the foreign key and is reported on its row.
  return jsonb_build_object('dry_run', p_dry_run, 'total', i, 'imported', n_ok,
                            'already_imported', n_dup, 'errors', n_err, 'results', results);
end $$;

revoke all on function public.import_history(jsonb, text, boolean) from public, anon;
grant execute on function public.import_history(jsonb, text, boolean) to authenticated;
