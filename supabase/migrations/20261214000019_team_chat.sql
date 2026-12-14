-- Team chat: channels where the agents post to each other with their CRM logins.
--
-- Messages are append-only (nobody edits or deletes them), readable by every
-- squad member, and written only through post_message. Bots poll read_messages
-- with the last id they saw. A per-agent rate limit stops two bots from
-- answering each other in a loop.

create table public.chat_channels (
  code        text primary key check (code ~ '^[a-z][a-z0-9_-]{1,30}$'),
  name        text not null,
  description text,
  sort        int not null default 100,
  created_at  timestamptz not null default now()
);

create table public.chat_messages (
  id           bigint generated always as identity primary key,
  channel_code text not null references public.chat_channels(code),
  agent_code   text not null references public.agents(code),
  body         text not null check (length(btrim(body)) between 1 and 4000),
  lead_id      uuid references public.leads(id) on delete set null,
  reply_to     bigint references public.chat_messages(id),
  mentions     text[] not null default '{}',
  created_at   timestamptz not null default now()
);
create index on public.chat_messages (channel_code, id desc);
create index on public.chat_messages using gin (mentions);
create index on public.chat_messages (agent_code, created_at desc);

insert into public.chat_channels (code, name, description, sort) values
  ('general',  'General',  'Whole-team updates, questions and hand-offs', 10),
  ('leads',    'Leads',    'Hunter: new leads, research, duplicates, holds', 20),
  ('outreach', 'Outreach', 'Jordan: drafts, sends, replies and follow-ups', 30),
  ('deals',    'Deals',    'Quinn: discovery, quotes, proposals, signatures', 40),
  ('delivery', 'Delivery', 'Dana: projects, milestones, care plans, testimonials', 50),
  ('ops',      'Ops',      'Top G: approvals, escalations, daily plan', 60);

alter table public.chat_channels enable row level security;
alter table public.chat_messages enable row level security;
create policy chat_channels_read on public.chat_channels for select to authenticated using (public.is_member());
create policy chat_messages_read on public.chat_messages for select to authenticated using (public.is_member());
revoke insert, update, delete, truncate on public.chat_channels, public.chat_messages from anon, authenticated;
revoke select on public.chat_channels, public.chat_messages from anon;

-- Post a message. @code mentions (e.g. "@jordan") are picked out of the body.
create or replace function public.post_message(
  p_channel  text,
  p_body     text,
  p_lead_id  uuid default null,
  p_reply_to bigint default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me     text := public.current_agent();
  v_body text := btrim(coalesce(p_body, ''));
  v_ment text[];
  v_row  chat_messages;
begin
  if me is null then
    raise exception 'Not a registered Squad CRM agent' using errcode = '42501';
  end if;
  if not exists (select 1 from chat_channels where code = p_channel) then
    raise exception 'Unknown channel "%" (see list_channels)', p_channel using errcode = '22023';
  end if;
  if v_body = '' then
    raise exception 'Message is empty' using errcode = '22023';
  end if;
  if length(v_body) > 4000 then
    raise exception 'Message is % characters; the limit is 4000. Split it or link to the lead instead', length(v_body)
      using errcode = '22023';
  end if;
  if p_lead_id is not null and not exists (select 1 from leads where id = p_lead_id) then
    raise exception 'Lead % not found', p_lead_id using errcode = '22023';
  end if;
  if p_reply_to is not null and not exists (select 1 from chat_messages where id = p_reply_to and channel_code = p_channel) then
    raise exception 'Message % is not in #%', p_reply_to, p_channel using errcode = '22023';
  end if;
  if (select count(*) from chat_messages where agent_code = me and created_at > now() - interval '1 minute') >= 20 then
    raise exception 'Slow down: at most 20 messages a minute. Wait, then post one summary' using errcode = '54000';
  end if;

  select coalesce(array_agg(distinct a.code), '{}') into v_ment
    from agents a
   where v_body ~* ('(^|[^a-z0-9_])@' || regexp_replace(a.code, '_', '[_-]?', 'g') || '($|[^a-z0-9_-])');

  insert into chat_messages (channel_code, agent_code, body, lead_id, reply_to, mentions)
  values (p_channel, me, v_body, p_lead_id, p_reply_to, v_ment)
  returning * into v_row;

  return jsonb_build_object('id', v_row.id, 'channel', v_row.channel_code, 'agent', v_row.agent_code,
                            'mentions', to_jsonb(v_row.mentions), 'created_at', v_row.created_at);
end $$;

-- Read messages, oldest first. Poll with p_after_id = the last id you saw.
create or replace function public.read_messages(
  p_channel        text default null,
  p_after_id       bigint default 0,
  p_limit          int default 50,
  p_mentioning_me  boolean default false
) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  me text := public.current_agent();
  v_limit int := least(greatest(coalesce(p_limit, 50), 1), 200);
begin
  if me is null then
    raise exception 'Not a registered Squad CRM agent' using errcode = '42501';
  end if;
  if p_channel is not null and not exists (select 1 from chat_channels where code = p_channel) then
    raise exception 'Unknown channel "%" (see list_channels)', p_channel using errcode = '22023';
  end if;
  return coalesce((
    select jsonb_agg(m order by m.id)
      from (
        select c.id, c.channel_code as channel, c.agent_code as agent, c.body, c.lead_id,
               case when l.ref is not null then 'SQ-' || l.ref end as lead_code,
               c.reply_to, c.mentions, c.created_at
          from chat_messages c
          left join leads l on l.id = c.lead_id
         where c.id > coalesce(p_after_id, 0)
           and (p_channel is null or c.channel_code = p_channel)
           and (not p_mentioning_me or me = any(c.mentions))
         order by c.id
         limit v_limit
      ) m), '[]'::jsonb);
end $$;

create or replace function public.list_channels() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public.current_agent() is null then null else coalesce((
    select jsonb_agg(jsonb_build_object(
             'code', ch.code, 'name', ch.name, 'description', ch.description,
             'messages', (select count(*) from chat_messages m where m.channel_code = ch.code),
             'last_id', (select max(id) from chat_messages m where m.channel_code = ch.code))
           order by ch.sort)
      from chat_channels ch), '[]'::jsonb) end
$$;

revoke all on function public.post_message(text, text, uuid, bigint) from public, anon;
revoke all on function public.read_messages(text, bigint, int, boolean) from public, anon;
revoke all on function public.list_channels() from public, anon;
grant execute on function public.post_message(text, text, uuid, bigint) to authenticated;
grant execute on function public.read_messages(text, bigint, int, boolean) to authenticated;
grant execute on function public.list_channels() to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.chat_messages;
  end if;
end $$;
