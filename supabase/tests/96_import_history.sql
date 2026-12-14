-- import_history (migration 20261214000018)
\set QUIET off
set client_min_messages = notice;

select tests.login('hunter');
set role authenticated;
do $$
declare r jsonb; v_code text;
begin
  r := public.create_leads_bulk('[{"business": "History Cafe", "city": "Austin", "country": "US", "source_key": "GROK-1"}]'::jsonb);
  perform tests.eq((r->>'created')::int, 1, 'history: lead created for import');
  v_code := r->'results'->0->>'code';

  r := public.import_history(jsonb_build_array(
    jsonb_build_object('lead_code', v_code, 'kind', 'sent', 'channel', 'email', 'occurred_at', '2026-11-20T10:00:00Z',
                       'summary', 'First email', 'body', 'Hi there', 'external_ref', 'msg-1'),
    jsonb_build_object('source_key', 'GROK-1', 'kind', 'reply', 'occurred_at', '2026-11-21T09:00:00Z', 'summary', 'They replied'),
    jsonb_build_object('business', 'history cafe!', 'kind', 'note', 'summary', 'Owner is Maria'),
    jsonb_build_object('business', 'Nobody Here', 'summary', 'x'),
    jsonb_build_object('lead_code', v_code, 'kind', 'fax', 'summary', 'x'),
    jsonb_build_object('lead_code', v_code, 'kind', 'note'),
    jsonb_build_object('kind', 'note', 'summary', 'General team note')
  ), p_dry_run => true);
  perform tests.eq((r->>'imported')::int, 4, 'history: dry run counts good rows');
  perform tests.eq((r->>'errors')::int, 3, 'history: bad rows reported, not fatal');
  perform tests.eq((select count(*) from public.activity_log where action like 'import_%'), 0::bigint, 'history: dry run stores nothing');
end $$;
reset role;

select tests.login('jordan');
set role authenticated;
do $$
declare r jsonb; ev jsonb; v_stage text;
begin
  ev := '[{"source_key": "GROK-1", "kind": "sent", "channel": "email", "occurred_at": "2026-11-20T10:00:00Z", "summary": "First email", "external_ref": "msg-1", "agent": "hunter"}]';
  r := public.import_history(ev);
  perform tests.eq((r->>'imported')::int, 1, 'history: event imported');
  r := public.import_history(ev);
  perform tests.eq((r->>'already_imported')::int, 1, 'history: repeat upload is skipped');
  perform tests.eq((select agent_code from public.activity_log where action = 'import_sent'), 'jordan',
                   'history: a bot cannot file under another agent');
  perform tests.eq((select created_at from public.activity_log where action = 'import_sent'),
                   '2026-11-20T10:00:00Z'::timestamptz, 'history: keeps the real time');
  select stage::text into v_stage from public.leads where source_key = 'GROK-1';
  perform tests.eq(v_stage, 'found', 'history: stage never moves');
end $$;
reset role;

select tests.login('top_g');
set role authenticated;
do $$
declare r jsonb;
begin
  r := public.import_history('[{"source_key": "GROK-1", "kind": "call", "summary": "Intro call", "occurred_at": "2026-11-22T15:00:00Z", "agent": "quinn"}]');
  perform tests.eq((r->>'imported')::int, 1, 'history: top_g can import');
  perform tests.eq((select agent_code from public.activity_log where action = 'import_call'), 'quinn',
                   'history: top_g files the event under the agent who did it');
  perform tests.expect_error($q$select public.create_leads_bulk('[{"business": "X"}]'::jsonb)$q$, 'not allowed');
end $$;
reset role;

select tests.login('letty');
set role authenticated;
select tests.expect_error($q$select public.import_history('[]'::jsonb)$q$, 'not allowed');
reset role;
