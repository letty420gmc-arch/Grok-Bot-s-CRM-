-- Team chat (migration 20261214000019)
\set QUIET off
set client_min_messages = notice;

select tests.login('hunter');
set role authenticated;
do $$
declare r jsonb; v_id bigint;
begin
  r := public.post_message('leads', 'Found 12 cafes in Austin. @jordan they are ready to screen; @Top-G fyi');
  v_id := (r->>'id')::bigint;
  perform tests.eq((select mentions from public.chat_messages where id = v_id), array['jordan', 'top_g'],
                   'chat: @mentions are picked out (any case, top-g/topg/top_g)');
  perform tests.eq((select agent_code from public.chat_messages where id = v_id), 'hunter', 'chat: posted as the caller');
  perform tests.expect_error($q$select public.post_message('nope', 'hi')$q$, 'Unknown channel');
  perform tests.expect_error($q$select public.post_message('leads', '   ')$q$, 'empty');
  perform tests.expect_error($q$select public.post_message('leads', repeat('x', 4001))$q$, 'limit is 4000');
  perform tests.expect_error($q$insert into public.chat_messages (channel_code, agent_code, body) values ('general', 'marvin', 'fake')$q$, 'permission denied');
  perform tests.expect_error($q$update public.chat_messages set body = 'edited'$q$, 'permission denied');
  perform tests.expect_error($q$delete from public.chat_messages$q$, 'permission denied');
end $$;
reset role;

select tests.login('jordan');
set role authenticated;
do $$
declare r jsonb; v_first bigint;
begin
  r := public.read_messages(p_mentioning_me => true);
  perform tests.eq(jsonb_array_length(r), 1, 'chat: jordan sees the message that mentions him');
  v_first := (r->0->>'id')::bigint;
  perform public.post_message('leads', 'On it', p_reply_to => v_first);
  r := public.read_messages('leads', v_first);
  perform tests.eq(jsonb_array_length(r), 1, 'chat: polling after the last id returns only newer messages');
  perform tests.eq((r->0->>'reply_to')::bigint, v_first, 'chat: replies point at their message');
  perform tests.expect_error(format($q$select public.post_message('general', 'x', p_reply_to => %s)$q$, v_first), 'is not in #general');
  perform tests.eq(jsonb_array_length(public.list_channels()), 6, 'chat: six channels');
  for i in 1..19 loop perform public.post_message('general', 'msg ' || i); end loop;
  perform tests.expect_error($q$select public.post_message('general', 'one too many')$q$, 'Slow down');
end $$;
reset role;

set role anon;
select tests.expect_error($q$select public.read_messages()$q$, 'permission denied');
select tests.expect_error($q$select count(*) from public.chat_messages$q$, 'permission denied');
reset role;
