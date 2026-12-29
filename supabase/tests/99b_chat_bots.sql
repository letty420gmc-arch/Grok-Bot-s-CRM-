-- Agents answer in team chat (migration 20261229000025)
\set QUIET off
set client_min_messages = notice;
delete from public.ai_connections;
delete from public.chat_replies;
update public.chat_messages set created_at = created_at - interval '1 day';

select tests.login('hunter');
set role authenticated;
do $$ begin
  perform tests.expect_error($q$select public.chat_claim('x')$q$, 'permission denied');
  perform tests.expect_error($q$select public.chat_finish(1, 'hunter', 1, null, 'x', null, null, 1, 1)$q$, 'permission denied');
  perform tests.expect_error($q$select public._wake_chat()$q$, 'permission denied');
  perform tests.expect_error($q$insert into public.chat_replies (message_id, agent_code, channel_code) values (1, 'hunter', 'general')$q$, 'permission denied');
  perform tests.expect_error($q$select public.set_team_chat_connection(gen_random_uuid())$q$, 'Only Letty and Marvin');
  perform tests.eq((public.team_chat_status()->>'on')::boolean, false, 'status: no AI yet');
end $$;
reset role;

select tests.login('letty');
set role authenticated;
do $$
declare a uuid; b uuid;
begin
  -- who is asked
  perform public.post_message('general', '@jordan and @hunter, what is next?');
  perform tests.eq((select array_agg(agent_code order by agent_code) from public.chat_replies where message_id = (select max(id) from public.chat_messages)),
    array['hunter', 'jordan'], 'queue: everyone who is named');
  perform public.post_message('outreach', 'How are the drafts going?');
  perform tests.eq((select array_agg(agent_code) from public.chat_replies where message_id = (select max(id) from public.chat_messages)),
    array['jordan'], 'queue: nobody named, so the channel''s own agent');
  perform public.post_message('general', '@marvin can you look at this?');
  perform tests.eq((select count(*)::int from public.chat_replies where message_id = (select max(id) from public.chat_messages)), 0, 'queue: people are not answered for');

  -- which AI
  a := public.save_ai_connection('deepseek', 'DeepSeek', null, 'sk-deepseek-aaaa1111');
  perform tests.eq((select team_chat from public.ai_connections where id = a), true, 'ai: the first key answers team chat');
  perform tests.eq((public.team_chat_status()->>'on')::boolean, false, 'ai: not before it has a model');
  b := public.save_ai_connection('anthropic', 'Claude', 'claude-opus-5-6', 'sk-ant-bbbb2222');
  perform tests.eq((select team_chat from public.ai_connections where id = b), false, 'ai: the second does not take over');
  perform public.bridge_hello(array['claude_plan']);
  perform tests.expect_error(format('select public.set_team_chat_connection(%L)', (select id from public.ai_connections where kind = 'plan')), 'needs an API key');
end $$;
reset role;

create or replace function pg_temp.pw() returns text language sql as $$ select decrypted_secret from vault.decrypted_secrets where name = 'squad_chat_secret' $$;
do $$ begin
  perform tests.eq(public.chat_claim(pg_temp.pw()), null::jsonb, 'claim: waits until a model is picked');
end $$;
select tests.login('letty');
set role authenticated;
do $$ begin
  perform public.save_ai_connection('deepseek', p_model => 'deepseek-chat', p_id => (select id from public.ai_connections where provider = 'deepseek'));
  perform tests.eq(public.team_chat_status()->>'owner', 'Letty', 'status: whose AI answers');
  perform tests.eq(public.team_chat_status()::text like '%sk-%', false, 'status: never the key');
end $$;
reset role;

-- the server's part: no signed-in user, as with the service key
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
do $$
declare j jsonb; k jsonb; m bigint; t int;
begin
  perform tests.eq(public.chat_claim('wrong'), null::jsonb, 'claim: needs the password');
  perform tests.eq(public.chat_claim(null), null::jsonb, 'claim: no password');
  j := public.chat_claim(pg_temp.pw());
  perform tests.eq(j->>'agent', 'hunter', 'claim: the oldest first');
  perform tests.eq(j->>'key', 'sk-deepseek-aaaa1111', 'claim: with the team''s key');
  perform tests.eq(position('You are Hunter' in j->'context'->>'system') > 0, true, 'context: who');
  perform tests.eq(position('what is next?' in j->'context'->>'user') > 0, true, 'context: what');
  m := (j->>'message')::bigint;

  perform public.chat_finish(m, 'hunter', 1, (j->>'id')::uuid, 'Austin cafes. @jordan can you draft three?', null, 'deepseek-chat', 900, 100);
  perform tests.eq((select agent_code || ':' || reply_to from public.chat_messages order by id desc limit 1), 'hunter:' || m, 'finish: posted as the agent, as a reply');
  perform tests.eq((select status from public.chat_replies where message_id = m and agent_code = 'hunter'), 'done', 'finish: done');
  perform tests.eq((select hop from public.chat_replies where message_id = (select max(id) from public.chat_messages) and agent_code = 'jordan'), 1, 'chain: Jordan is asked in turn');
  perform tests.eq((select (payload->>'tokens')::int from public.activity_log where action = 'answer_chat' order by id desc limit 1), 1000, 'finish: tokens logged');
  select count(*) into t from public.chat_messages;
  perform public.chat_finish(m, 'hunter', 1, (j->>'id')::uuid, 'Again', null, null, 1, 1);
  perform tests.eq((select count(*)::int from public.chat_messages), t, 'finish: never twice');

  -- failures are tried again, then shown
  j := public.chat_claim(pg_temp.pw());
  perform tests.eq(j->>'agent', 'jordan', 'claim: next');
  perform public.chat_finish(m, 'jordan', 1, (j->>'id')::uuid, null, 'out of credit', null, null, null);
  perform tests.eq((select status || ':' || error from public.chat_replies where message_id = m and agent_code = 'jordan'), 'queued:out of credit', 'error: tried again');
  update public.chat_replies set tries = 2, next_try_at = now() - interval '1 second' where message_id = m and agent_code = 'jordan';
  k := public.chat_claim(pg_temp.pw());
  perform tests.eq((k->>'try')::int, 3, 'error: third try');
  perform public.chat_finish(m, 'jordan', 3, (k->>'id')::uuid, null, 'out of credit', null, null, null);
  perform tests.eq((select status from public.chat_replies where message_id = m and agent_code = 'jordan'), 'error', 'error: stops after three');

  -- the chain ends
  loop
    j := public.chat_claim(pg_temp.pw());
    exit when j is null;
    perform public.chat_finish((j->>'message')::bigint, j->>'agent', 1, (j->>'id')::uuid,
      case j->>'agent' when 'hunter' then '@jordan over to you' else '@hunter over to you' end, null, null, 1, 1);
    t := t + 1;
    if t > 1000 then raise exception 'agents talk forever'; end if;
  end loop;
  perform tests.eq((select max(hop) from public.chat_replies), 2, 'chain: at most two agent-to-agent replies');

  -- the hourly limit
  insert into public.chat_replies (message_id, agent_code, channel_code, status, started_at)
    select c.id, a.code, c.channel_code, 'done', now() from public.chat_messages c, public.agents a limit 60 on conflict do nothing;
  update public.chat_replies set started_at = now();
  insert into public.chat_replies (message_id, agent_code, channel_code) values (m, 'dana', 'general') on conflict (message_id, agent_code) do update set status = 'queued';
  if (select count(*) from public.chat_replies where started_at > now() - interval '1 hour') >= 60 then
    perform tests.eq(public.chat_claim(pg_temp.pw()), null::jsonb, 'limit: the rest waits');
  else raise exception 'limit test needs 60 rows'; end if;
  delete from public.chat_replies;
end $$;

-- the question asked "through team chat" in Ask and Squad World gets the answer; the agent's own login wins
select tests.login('letty');
set role authenticated;
select public.ask_agent('dana', 'Which project is late?', 'chat') is not null as asked;
select public.ask_agent('quinn', 'Any open quote?', 'chat') is not null as asked;
reset role;
select tests.login('quinn');
set role authenticated;
do $$ begin
  perform public.post_message('general', 'Two are open.', p_reply_to => (select max(id) from public.chat_messages where body like '@quinn Any%'));
end $$;
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
do $$
declare j jsonb;
begin
  j := public.chat_claim(pg_temp.pw());
  perform tests.eq(j->>'agent', 'dana', 'own login: Quinn is not answered for again');
  perform public.chat_finish((j->>'message')::bigint, 'dana', 1, (j->>'id')::uuid, 'None.', null, null, 1, 1);
  perform tests.eq((select answer from public.agent_prompts where agent_code = 'dana' order by created_at desc limit 1), 'None.', 'ask: the reply is the answer');
  perform tests.eq(public.chat_claim(pg_temp.pw()), null::jsonb, 'nothing left');
end $$;
select tests.login('letty');
set role authenticated;
do $$ begin
  perform public.delete_ai_connection((select id from public.ai_connections where provider = 'deepseek'));
  perform tests.eq((select provider from public.ai_connections where team_chat), 'anthropic', 'ai: deleting it hands over to the next key');
  perform public.set_team_chat_connection((select id from public.ai_connections where provider = 'anthropic'), false);
  perform tests.eq((public.team_chat_status()->>'on')::boolean, false, 'ai: can be switched off');
end $$;
reset role;
