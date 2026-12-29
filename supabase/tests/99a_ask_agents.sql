-- AI connections, ask an agent, plan bridge, logins (migration 20261222000024)
\set QUIET off
set client_min_messages = notice;

-- agents get nothing
select tests.login('hunter');
set role authenticated;
select tests.expect_error($q$select public.save_ai_connection('openai', p_api_key => 'sk-test-12345678')$q$, 'Only Letty and Marvin');
select tests.expect_error($q$select public.ask_agent('jordan', 'hi')$q$, 'Only Letty and Marvin');
select tests.expect_error($q$select public.list_logins()$q$, 'Only Letty and Marvin');
select tests.expect_error($q$select public.authorize_login_reset('hunter')$q$, 'Only Letty and Marvin');
select tests.expect_error($q$select public.bridge_claim(array['claude_plan'])$q$, 'Only Letty and Marvin');
reset role;

select tests.login('letty');
set role authenticated;
do $$
declare v uuid; r jsonb;
begin
  perform tests.expect_error($q$select public.ask_agent('hunter', 'hi')$q$, 'Connect an AI first');
  perform tests.expect_error($q$select public.save_ai_connection('openai')$q$, 'Paste the API key');
  perform tests.expect_error($q$select public.save_ai_connection('claude_plan', p_api_key => 'sk-test-12345678')$q$, 'own computer');
  perform tests.expect_error($q$select public.save_ai_connection('custom', p_api_key => 'sk-test-12345678', p_base_url => 'http://x.com')$q$, 'public https');
  perform tests.expect_error($q$select public.save_ai_connection('custom', p_api_key => 'sk-test-12345678', p_base_url => 'https://127.0.0.1/v1')$q$, 'public https');
  perform tests.expect_error($q$select public.save_ai_connection('custom', p_api_key => 'sk-test-12345678', p_base_url => 'https://localhost/v1')$q$, 'public https');
  v := public.save_ai_connection('anthropic', 'Work key', 'claude-opus-5-6', 'sk-ant-test-abcd1234');
  perform tests.eq((select key_hint from public.ai_connections where id = v), '1234', 'ai: only the last 4 characters are visible');
  perform tests.eq((select is_default from public.ai_connections where id = v), true, 'ai: the first connection is the default');
  perform tests.expect_error($q$select secret_id from public.ai_connections$q$, 'permission denied');
  perform tests.expect_error($q$select * from vault.decrypted_secrets$q$, 'permission denied');
  perform tests.expect_error(format($q$select public.ai_connection_secret(%L, auth.uid())$q$, v), 'permission denied');
  perform tests.expect_error($q$update public.ai_connections set label = 'x'$q$, 'permission denied');
  perform tests.expect_error($q$insert into public.agent_prompts (agent_code, asked_by, route, source, prompt) values ('hunter','marvin','ai','crm','x')$q$, 'permission denied');
  perform tests.expect_error($q$select public.ask_agent('marvin', 'hi')$q$, 'no AI agent');
  r := public.ask_agent('hunter', 'Which leads look best?', p_source => 'world');
  perform tests.eq(r->>'status', 'queued', 'ask: queued');
  perform tests.eq(r->>'kind', 'api_key', 'ask: uses the default connection');
  perform tests.eq((public.ask_agent('claude', 'What did you build?')->>'agent_code'), 'claude', 'ask: Claude can be asked too');
end $$;
reset role;

-- the server claims it once, for the right person only
do $$
declare p uuid; r jsonb; letty uuid; marvin uuid;
begin
  select id into p from public.agent_prompts where agent_code = 'hunter';
  select auth_user_id into letty from public.agents where code = 'letty';
  select auth_user_id into marvin from public.agents where code = 'marvin';
  perform tests.eq(public.ai_claim_prompt(p, marvin), null::jsonb, 'claim: another owner cannot run it');
  r := public.ai_claim_prompt(p, letty);
  perform tests.eq(r->>'key', 'sk-ant-test-abcd1234', 'claim: the server gets the key');
  perform tests.eq(position('You are Hunter' in r->'context'->>'system') > 0, true, 'claim: answers as the agent');
  perform tests.eq(position('Which leads look best?' in r->'context'->>'user') > 0, true, 'claim: carries the question');
  perform tests.eq(public.ai_claim_prompt(p, letty), null::jsonb, 'claim: only once');
  perform public.ai_finish_prompt(p, 'The cafes in Austin.', null, 'claude-opus-5-6', 900, 100);
  perform tests.eq((select status from public.agent_prompts where id = p), 'done', 'finish: done');
  perform tests.eq((select (payload->>'tokens')::int from public.activity_log where action = 'answer_prompt' order by id desc limit 1), 1000, 'finish: tokens logged for the agent');
  perform tests.eq((select count(*)::int from public.activity_log where action = 'answer_prompt' and summary ilike '%leads look best%'), 0, 'finish: the question stays private');
end $$;

-- private to the owner who asked
select tests.login('marvin');
set role authenticated;
do $$ begin
  perform tests.eq((select count(*)::int from public.agent_prompts), 0, 'ask: Marvin does not see Letty''s questions');
  perform tests.eq((select count(*)::int from public.ai_connections), 0, 'ai: Marvin does not see Letty''s connections');
  perform tests.expect_error($q$select public.authorize_login_reset('letty')$q$, 'Only Letty can change');
end $$;
reset role;

-- paid plan through the bridge, and the Grok bot through chat
select tests.login('letty');
set role authenticated;
do $$
declare c uuid; r jsonb; q jsonb;
begin
  perform public.bridge_hello(array['claude_plan']);
  select id into c from public.ai_connections where provider = 'claude_plan';
  perform tests.eq((select is_default from public.ai_connections where id = c), false, 'plan: does not take over the default');
  q := public.ask_agent('hunter', 'And second best?', p_connection => c);
  perform tests.eq(public.bridge_claim(array['codex_plan']), null::jsonb, 'bridge: only takes its own plans');
  r := public.bridge_claim(array['claude_plan']);
  perform tests.eq(r->>'id', q->>'id', 'bridge: claims the question');
  perform tests.eq(r->'context'->'history'->0->>'a', 'The cafes in Austin.', 'bridge: remembers the conversation');
  perform tests.eq(r ? 'key', false, 'bridge: never receives a key');
  perform public.bridge_finish((q->>'id')::uuid, 'The gyms.', null, 'claude', 10, 5);
  perform tests.eq((select answer from public.agent_prompts where id = (q->>'id')::uuid), 'The gyms.', 'bridge: answer saved');

  q := public.ask_agent('jordan', 'Status on the drafts?', 'chat');
  perform tests.eq((select mentions from public.chat_messages where id = (q->>'chat_message_id')::bigint), array['jordan'], 'chat route: mentions the bot');
  perform tests.expect_error($q$select public.authorize_login_reset('marvin')$q$, 'Only Marvin can change');
  perform tests.eq(public.authorize_login_reset('jordan') is not null, true, 'logins: an owner can reset an AI agent');
  perform tests.eq(jsonb_array_length(public.list_logins()), 11, 'logins: all accounts are listed');
end $$;
reset role;
update public.ai_connections set bridge_seen_at = now() - interval '5 minutes' where provider = 'claude_plan';
select tests.login('letty');
set role authenticated;
select tests.expect_error($q$select public.ask_agent('hunter', 'x', p_connection => (select id from public.ai_connections where provider = 'claude_plan'))$q$, 'not connected right now');
reset role;

-- a minute's quota was used up by the chat tests, so start Jordan fresh
update public.chat_messages set created_at = created_at - interval '5 minutes' where agent_code = 'jordan';
select tests.login('jordan');
set role authenticated;
do $$
begin
  perform public.post_message('general', 'Three are ready.', p_reply_to => (select max(id) from public.chat_messages where body like '@jordan Status%'));
end $$;
reset role;
do $$ begin
  perform tests.eq((select answer from public.agent_prompts where route = 'chat'), 'Three are ready.', 'chat route: the bot''s reply is the answer');
end $$;

select tests.login('letty');
set role authenticated;
do $$ begin
  perform public.delete_ai_connection((select id from public.ai_connections where provider = 'anthropic'));
  perform tests.eq((select count(*)::int from public.ai_connections where is_default), 1, 'ai: deleting the default promotes the next');
end $$;
reset role;
do $$ begin perform tests.eq((select count(*)::int from vault.secrets where name like 'squad-ai-%'), 0, 'ai: the key is deleted with its connection'); end $$;
set role anon;
select tests.expect_error($q$select public.ask_agent('hunter', 'x')$q$, 'permission denied');
select tests.expect_error($q$select count(*) from public.ai_connections$q$, 'permission denied');
reset role;
