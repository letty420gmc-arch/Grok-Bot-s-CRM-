-- Agents do CRM work for an owner's question (migration 20261230000026)
\set QUIET off
set client_min_messages = notice;
delete from public.ai_connections;

select tests.login('hunter');
set role authenticated;
select tests.expect_error($q$select public.agent_tool(gen_random_uuid(), 'create_lead', '{}')$q$, 'permission denied');
select tests.expect_error($q$select public._agent_tools('hunter')$q$, 'permission denied');
reset role;

-- every tool exists, once, with a usable description of its arguments
do $$
declare r record;
begin
  for r in select a.code, t.name, t.hidden from public.agents a, public._agent_tools(a.code) t loop
    perform tests.eq((select count(*)::int from pg_proc where pronamespace = 'public'::regnamespace and proname in (r.name, '_tool_' || r.name)), 1, r.name || ' exists once');
    perform tests.eq((select count(*)::int from unnest(r.hidden) h where h not in (select arg from public._tool_args(r.name))), 0, r.name || ' hides real arguments');
  end loop;
  perform tests.eq((select count(*)::int from public._agent_tools('marvin')), 0, 'people have no tools');
  perform tests.eq((select count(*)::int from public.agents a, public._agent_tools(a.code) t
    where t.name in ('record_approval', 'review_gig_proposal', 'log_send', 'mark_gig_applied', 'sign_deal', 'record_payment', 'delete_lead', 'set_manual_check')), 0, 'never: approving, sending, signing, paying, deleting');
end $$;

select tests.login('letty');
set role authenticated;
do $$ begin
  perform public.save_ai_connection('deepseek', 'DeepSeek', 'deepseek-chat', 'sk-deepseek-aaaa1111');
  perform public.ask_agent('hunter', 'Add Tool Test Cafe in Austin');
  perform public.ask_agent('jordan', 'Screen it');
end $$;
reset role;

create or replace function pg_temp.q(p text) returns uuid language sql as $$ select id from public.agent_prompts where agent_code = p order by created_at desc limit 1 $$;
do $$ begin
  perform tests.expect_error(format('select public.agent_tool(%L, ''dashboard_metrics'', ''{}'')', pg_temp.q('hunter')), 'not being answered');
end $$;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
do $$
declare v_user uuid; j jsonb; r jsonb; h uuid := pg_temp.q('hunter'); d uuid := pg_temp.q('jordan'); l uuid;
begin
  select auth_user_id into v_user from public.agents where code = 'letty';
  j := public.ai_claim_prompt(h, v_user);
  perform tests.eq(position('tools that work in the real CRM' in j -> 'context' ->> 'system') > 0, true, 'context: can act');
  perform tests.eq((select t -> 'parameters' -> 'required' from jsonb_array_elements(j -> 'context' -> 'tools') t where t ->> 'name' = 'create_lead'), '["p_business"]'::jsonb, 'schema: required');
  perform tests.eq((select t -> 'parameters' -> 'properties' ? 'p_force' from jsonb_array_elements(j -> 'context' -> 'tools') t where t ->> 'name' = 'create_lead'), false, 'schema: hidden');

  r := public.agent_tool(h, 'create_lead', '{"p_business":"Tool Test Cafe","p_city":"Austin","p_country":"US","p_website":"tooltestcafe.com","p_email":"hi@tooltestcafe.com","p_service_interest":["presence"],"p_notes":null,"p_details":{"domain_status":"VERIFIED","domain_proof_url":"https://tooltestcafe.com"}}');
  perform tests.eq(r ->> 'status', 'created', 'hunter: ' || r::text);
  l := (r ->> 'lead_id')::uuid;
  perform tests.eq((select created_by from public.leads where id = l), 'hunter', 'the lead is Hunter''s');
  perform tests.eq((select count(*)::int from public.activity_log where agent_code = 'hunter' and lead_id = l) > 0, true, 'logged as Hunter');
  r := public.agent_tool(h, 'create_lead', '{"p_business":"Tool Test Cafe","p_website":"tooltestcafe.com","p_country":"US"}');
  perform tests.eq(r ->> 'status', 'duplicate', 'rules hold: duplicates');
  r := public.agent_tool(h, 'create_lead', '{"p_business":"Cafe Cruz","p_city":"Santa Cruz de la Sierra","p_country":"BO"}');
  perform tests.eq(r ->> 'status', 'excluded_region', 'rules hold: region');
  perform tests.eq(public.agent_tool(h, 'create_lead', '{"p_business":"X","p_force":true}') ->> 'error', 'Unknown argument: p_force', 'hidden arguments are refused');
  perform tests.eq(public.agent_tool(h, 'create_lead', '{}') ->> 'error', 'p_business is required', 'missing arguments');
  perform tests.eq(public.agent_tool(h, 'record_approval', '{}') ? 'error', true, 'no approving');
  perform tests.eq(public.agent_tool(h, 'screen_lead', jsonb_build_object('p_lead_id', l, 'p_passes', true)) ? 'error', true, 'only one''s own job');
  perform tests.eq(jsonb_array_length(public.agent_tool(h, 'find_leads', '{"p_search":"tool test"}')), 1, 'find_leads');
  perform tests.eq((select actions -> 0 ->> 'about' from public.agent_prompts where id = h) like 'SQ-% Tool Test Cafe', true, 'the owner sees what was done');
  perform tests.eq((select actions -> 1 ->> 'ok' from public.agent_prompts where id = h), 'false', 'and what was refused');

  j := public.ai_claim_prompt(d, v_user);
  r := public.agent_tool(d, 'screen_lead', jsonb_build_object('p_lead_id', l, 'p_passes', true, 'p_fit_score', 80));
  perform tests.eq(r ->> 'status', 'screened', 'jordan: ' || r::text);
  r := public.agent_tool(d, 'create_draft', jsonb_build_object('p_lead_id', l, 'p_body', 'Hi, your menu is hard to read on a phone. We fix that in a week. Want to see how?', 'p_channel', 'email', 'p_subject', 'Your menu', 'p_recipient', 'hi@tooltestcafe.com'));
  perform tests.eq(r ? 'draft_id', true, 'jordan: ' || r::text);
  r := public.agent_tool(d, 'submit_draft_batch', jsonb_build_object('p_draft_ids', jsonb_build_array(r ->> 'draft_id')));
  perform tests.eq(r ? 'error', true, 'rules hold: Marvin checks first');
  perform tests.eq((select status::text from public.outreach_drafts where lead_id = l), 'ready', 'a refused step changes nothing');
  perform public.agent_tool(d, 'follow_ups_due', '{}');
  perform public.agent_tool(d, 'get_portfolio', '{}');
  perform tests.eq((select count(*)::int from public.agent_prompts p, jsonb_array_elements(p.actions) x where p.id = d and x ->> 'tool' in ('follow_ups_due', 'get_portfolio') and not (x ->> 'ok')::boolean), 0, 'lookups work');

  perform public.ai_finish_prompt(h, 'Added it.', null, 'deepseek-chat', 10, 5);
  perform tests.expect_error(format('select public.agent_tool(%L, ''dashboard_metrics'', ''{}'')', h), 'not being answered');
end $$;

-- a plan (on someone's computer) still only answers
select tests.login('letty');
set role authenticated;
do $$
declare j jsonb;
begin
  perform public.bridge_hello(array['claude_plan']);
  perform public.ask_agent('hunter', 'And now?', p_connection => (select id from public.ai_connections where kind = 'plan'));
  j := public.bridge_claim(array['claude_plan']);
  perform tests.eq(j -> 'context' ? 'tools', false, 'plan: no tools');
  perform tests.eq(position('You cannot act' in j -> 'context' ->> 'system') > 0, true, 'plan: told so');
  perform tests.eq(position('create_lead SQ-' in j -> 'context' ->> 'history') > 0, true, 'history: what was really done');
end $$;
reset role;
