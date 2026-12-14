-- =============================================================================
-- Squad CRM — 20261214000021: the Gigs team, a second workspace
--
-- Letty's second Grok Bot account runs a team that finds online jobs and gigs
-- in web design, AI automations and AI services. It gets its own workspace:
--   * agents.team: 'owners' (letty, marvin) · 'agency' (the original squad) · 'gigs'
--   * the agency workspace (leads, drafts, deals, ...) is readable only by the
--     agency team and the owners: is_member() now means "agency or owner"
--   * the gigs workspace (gigs, gig history, gig chat) is readable only by the
--     gigs team and the owners
--   * activity_log and chat are split by team
--   * a pre-request check stops a gigs agent calling any agency function
-- Marvin stays the sole approver (migration 14): a gig proposal is sent only
-- after he approves it.
-- =============================================================================

-- ---- teams -------------------------------------------------------------------
alter table public.agents add column team text not null default 'agency'
  check (team in ('owners', 'agency', 'gigs'));
update public.agents set team = 'owners' where code in ('letty', 'marvin');

insert into public.agents (code, name, kind, title, description, color, team) values
  ('gig_lead',      'Gig Lead',  'ai', 'Gigs coordinator', 'Runs the gigs team: daily plan, priorities, hand-offs, reports to the owners.', '#e879f9', 'gigs'),
  ('gig_scout',     'Scout',     'ai', 'Gig finder',       'Scrapes job boards and marketplaces for web design, AI automation and AI services work and records each gig.', '#22d3ee', 'gigs'),
  ('gig_qualifier', 'Qualifier', 'ai', 'Gig qualifier',    'Checks each gig (budget, client, fit, competition), scores it, and passes or drops it.', '#a3e635', 'gigs'),
  ('gig_bidder',    'Bidder',    'ai', 'Proposals',        'Writes the proposal and bid for qualified gigs, applies once Marvin approves, tracks interviews and outcomes.', '#fbbf24', 'gigs')
on conflict (code) do nothing;

create or replace function public.current_team() returns text
language sql stable security definer set search_path = public as $$
  select team from public.agents where code = public.current_agent()
$$;

-- Agency workspace: the agency squad and the owners. (Was: any agent.)
create or replace function public.is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.current_team() in ('agency', 'owners'), false)
$$;

-- Gigs workspace: the gigs team and the owners.
create or replace function public.is_gig_member() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.current_team() in ('gigs', 'owners'), false)
$$;

drop policy if exists agents_read on public.agents;
create policy agents_read on public.agents for select to authenticated
  using (public.is_member() or (public.is_gig_member() and team in ('gigs', 'owners')));

-- ---- activity log split by team ---------------------------------------------
alter table public.activity_log add column team text not null default 'agency'
  check (team in ('agency', 'gigs'));
create index on public.activity_log (team, created_at desc);

create or replace function public.set_activity_team() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.entity_type = 'gig' or (select team from agents where code = new.agent_code) = 'gigs' then
    new.team := 'gigs';
  end if;
  return new;
end $$;
create trigger activity_team before insert on public.activity_log
  for each row execute function public.set_activity_team();

drop policy if exists activity_read on public.activity_log;
create policy activity_read on public.activity_log for select to authenticated
  using ((team = 'agency' and public.is_member()) or (team = 'gigs' and public.is_gig_member()));

-- ---- chat split by team -------------------------------------------------------
alter table public.chat_channels add column team text not null default 'agency'
  check (team in ('agency', 'gigs'));
insert into public.chat_channels (code, name, description, sort, team) values
  ('gig-general',   'Gigs · General',   'Gigs team: updates, questions and hand-offs', 110, 'gigs'),
  ('gig-finds',     'Gigs · Finds',     'Scout: new gigs and job posts worth a look',  120, 'gigs'),
  ('gig-proposals', 'Gigs · Proposals', 'Qualifier and Bidder: scoring, proposals, applications, outcomes', 130, 'gigs');

create or replace function public.can_see_channel(p_channel text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from chat_channels c where c.code = p_channel
                  and ((c.team = 'agency' and public.is_member()) or (c.team = 'gigs' and public.is_gig_member())))
$$;

drop policy if exists chat_channels_read on public.chat_channels;
drop policy if exists chat_messages_read on public.chat_messages;
create policy chat_channels_read on public.chat_channels for select to authenticated
  using ((team = 'agency' and public.is_member()) or (team = 'gigs' and public.is_gig_member()));
create policy chat_messages_read on public.chat_messages for select to authenticated
  using (public.can_see_channel(channel_code));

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
  if not public.can_see_channel(p_channel) then
    raise exception 'Unknown channel "%" (see list_channels)', p_channel using errcode = '22023';
  end if;
  if v_body = '' then
    raise exception 'Message is empty' using errcode = '22023';
  end if;
  if length(v_body) > 4000 then
    raise exception 'Message is % characters; the limit is 4000. Split it or link to the lead instead', length(v_body)
      using errcode = '22023';
  end if;
  if p_lead_id is not null and not (public.is_member() and exists (select 1 from leads where id = p_lead_id)) then
    raise exception 'Lead % not found', p_lead_id using errcode = '22023';
  end if;
  if p_reply_to is not null and not exists (select 1 from chat_messages where id = p_reply_to and channel_code = p_channel) then
    raise exception 'Message % is not in #%', p_reply_to, p_channel using errcode = '22023';
  end if;
  if (select count(*) from chat_messages where agent_code = me and created_at > now() - interval '1 minute') >= 20 then
    raise exception 'Slow down: at most 20 messages a minute. Wait, then post one summary' using errcode = '54000';
  end if;

  -- Only people on the channel's team (and the owners) can be mentioned.
  select coalesce(array_agg(distinct a.code), '{}') into v_ment
    from agents a, chat_channels ch
   where ch.code = p_channel and a.team in (ch.team, 'owners')
     and v_body ~* ('(^|[^a-z0-9_])@' || regexp_replace(a.code, '_', '[_-]?', 'g') || '($|[^a-z0-9_-])');

  insert into chat_messages (channel_code, agent_code, body, lead_id, reply_to, mentions)
  values (p_channel, me, v_body, p_lead_id, p_reply_to, v_ment)
  returning * into v_row;

  return jsonb_build_object('id', v_row.id, 'channel', v_row.channel_code, 'agent', v_row.agent_code,
                            'mentions', to_jsonb(v_row.mentions), 'created_at', v_row.created_at);
end $$;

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
  if p_channel is not null and not public.can_see_channel(p_channel) then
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
           and public.can_see_channel(c.channel_code)
           and (not p_mentioning_me or me = any(c.mentions))
         order by c.id
         limit v_limit
      ) m), '[]'::jsonb);
end $$;

create or replace function public.list_channels() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public.current_agent() is null then null else coalesce((
    select jsonb_agg(jsonb_build_object(
             'code', ch.code, 'name', ch.name, 'description', ch.description, 'team', ch.team,
             'messages', (select count(*) from chat_messages m where m.channel_code = ch.code),
             'last_id', (select max(id) from chat_messages m where m.channel_code = ch.code))
           order by ch.sort)
      from chat_channels ch where public.can_see_channel(ch.code)), '[]'::jsonb) end
$$;

-- ---- gigs ---------------------------------------------------------------------
create type public.gig_stage as enum
  ('found', 'qualified', 'proposal_ready', 'approved', 'applied', 'interviewing', 'won', 'lost', 'passed');

create table public.gigs (
  id               uuid primary key default gen_random_uuid(),
  ref              bigint generated always as identity unique,      -- "GIG-12"
  title            text not null check (length(btrim(title)) between 1 and 300),
  platform         text not null default 'other',
  url              text,
  url_norm         text unique,
  external_id      text,
  category         text not null default 'other'
                   check (category in ('web_design', 'ai_automation', 'ai_services', 'other')),
  description      text,
  skills           text[] not null default '{}',
  client_name      text,
  client_country   text,
  client_rating    numeric check (client_rating between 0 and 5),
  client_spend     numeric check (client_spend >= 0),
  payment_verified boolean,
  budget_type      text not null default 'unknown' check (budget_type in ('fixed', 'hourly', 'unknown')),
  budget_min       numeric check (budget_min >= 0),
  budget_max       numeric check (budget_max >= 0),
  currency         text not null default 'USD',
  posted_at        timestamptz,
  deadline_at      timestamptz,
  proposals_count  int check (proposals_count >= 0),
  fit_score        int check (fit_score between 0 and 100),
  fit_notes        text,
  stage            public.gig_stage not null default 'found',
  stage_changed_at timestamptz not null default now(),
  proposal         text,
  bid_amount       numeric check (bid_amount >= 0),
  bid_type         text check (bid_type in ('fixed', 'hourly')),
  review_note      text,
  approved_by      text references public.agents(code),
  approved_at      timestamptz,
  applied_at       timestamptz,
  application_ref  text,
  outcome_notes    text,
  won_amount       numeric check (won_amount >= 0),
  source_key       text,
  imported         boolean not null default false,
  created_by       text references public.agents(code),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint gig_budget_order check (budget_min is null or budget_max is null or budget_min <= budget_max)
);
create unique index gigs_platform_external_id on public.gigs (platform, external_id) where external_id is not null;
create index on public.gigs (stage, created_at desc);
create index on public.gigs (category);
create trigger gigs_touch before update on public.gigs for each row execute function public.touch_updated_at();

alter table public.gigs enable row level security;
create policy gigs_read on public.gigs for select to authenticated using (public.is_gig_member());
revoke insert, update, delete, truncate on public.gigs from anon, authenticated;
revoke select on public.gigs from anon;

create or replace function public.norm_url(p text) returns text
language sql immutable set search_path = public as $$
  select nullif(regexp_replace(regexp_replace(lower(btrim(coalesce(p, ''))), '^https?://(www\.)?', ''), '[/#?]+$', ''), '')
$$;

create or replace function public.gig_code(p_ref bigint) returns text
language sql immutable as $$ select 'GIG-' || p_ref $$;

-- Raises unless the caller is on the gigs team in one of the roles (Marvin always passes).
create or replace function public.require_gig_agent(variadic roles text[]) returns text
language plpgsql stable security definer set search_path = public as $$
declare me text := public.current_agent();
begin
  if me is null then
    raise exception 'Not a registered Squad CRM agent' using errcode = '42501';
  end if;
  if public.is_admin() or (me = any(roles) and public.current_team() = 'gigs') then
    return me;
  end if;
  raise exception 'Agent % is not allowed to perform this action (allowed: %, or an admin)',
    me, array_to_string(roles, ', ') using errcode = '42501';
end $$;

create or replace function public.find_gig(p_ref text) returns uuid
language sql stable security definer set search_path = public as $$
  select id from gigs
   where id::text = p_ref
      or ref = nullif(regexp_replace(case when p_ref ~* '^gig-?\d+$' then p_ref else '' end, '\D', '', 'g'), '')::bigint
      or url_norm = public.norm_url(p_ref)
   limit 1
$$;

create or replace function public.gig_move(p_gig uuid, p_to public.gig_stage, p_summary text, p_payload jsonb default '{}')
returns void language plpgsql security definer set search_path = public as $$
declare v_from public.gig_stage;
begin
  select stage into v_from from gigs where id = p_gig;
  update gigs set stage = p_to, stage_changed_at = now() where id = p_gig;
  perform public.log_activity('gig_' || p_to::text, 'gig', p_gig, null, p_summary,
    coalesce(p_payload, '{}') || jsonb_build_object('from', v_from, 'to', p_to));
end $$;
revoke all on function public.gig_move(uuid, public.gig_stage, text, jsonb) from public, anon, authenticated;

-- Add up to 100 gigs. Duplicates (same link, or same platform + job id) are reported, not stored.
-- p_import = true (gig_lead or Marvin only) brings in past gigs with their real stage and dates.
create or replace function public.create_gigs_bulk(
  p_gigs jsonb, p_dry_run boolean default false, p_import boolean default false, p_source text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_gig_agent('gig_scout', 'gig_lead');
  g jsonb; i int := 0; v_id uuid; v_ref bigint; v_dup text; v_err text; v_status text;
  v_stage public.gig_stage; v_url text; results jsonb := '[]';
  n_new int := 0; n_dup int := 0; n_err int := 0;
begin
  if p_gigs is null or jsonb_typeof(p_gigs) <> 'array' then
    raise exception 'p_gigs must be a JSON array' using errcode = '22023';
  end if;
  if jsonb_array_length(p_gigs) > 100 then
    raise exception 'At most 100 gigs per call (got %); split the list', jsonb_array_length(p_gigs) using errcode = '22023';
  end if;
  if p_import and me not in ('gig_lead', 'marvin') then
    raise exception 'Only gig_lead (or Marvin) may import past gigs' using errcode = '42501';
  end if;

  for g in select * from jsonb_array_elements(p_gigs) loop
    i := i + 1; v_id := null; v_ref := null; v_dup := null; v_err := null;
    begin
      if jsonb_typeof(g) <> 'object' then raise exception 'row must be an object'; end if;
      if nullif(btrim(g->>'title'), '') is null then raise exception 'title is required'; end if;
      v_url := public.norm_url(g->>'url');
      v_stage := coalesce(nullif(g->>'stage', ''), 'found')::public.gig_stage;
      if not p_import and v_stage <> 'found' then
        raise exception 'new gigs start as "found" (use p_import for past gigs)';
      end if;
      if p_import and v_stage in ('proposal_ready', 'approved') then
        raise exception 'past gigs come in as found, qualified, applied, interviewing, won, lost or passed';
      end if;

      select gig_code(ref) into v_dup from gigs
       where (v_url is not null and url_norm = v_url)
          or (nullif(g->>'external_id', '') is not null and platform = lower(coalesce(nullif(g->>'platform', ''), 'other'))
              and external_id = g->>'external_id')
       limit 1;
      if v_dup is not null then
        v_status := 'duplicate'; n_dup := n_dup + 1;
      elsif p_dry_run then
        v_status := 'ok'; n_new := n_new + 1;
      else
        insert into gigs (title, platform, url, url_norm, external_id, category, description, skills,
                          client_name, client_country, client_rating, client_spend, payment_verified,
                          budget_type, budget_min, budget_max, currency, posted_at, deadline_at, proposals_count,
                          fit_score, fit_notes, stage, proposal, bid_amount, bid_type, applied_at, application_ref,
                          outcome_notes, won_amount, source_key, imported, created_by, created_at)
        values (btrim(g->>'title'), lower(coalesce(nullif(g->>'platform', ''), 'other')), g->>'url', v_url,
                nullif(g->>'external_id', ''), coalesce(nullif(g->>'category', ''), 'other'), g->>'description',
                coalesce((select array_agg(btrim(x)) from jsonb_array_elements_text(
                           case jsonb_typeof(g->'skills') when 'array' then g->'skills'
                                when 'string' then to_jsonb(string_to_array(g->>'skills', ',')) else '[]' end) x
                          where btrim(x) <> ''), '{}'),
                g->>'client_name', g->>'client_country', (g->>'client_rating')::numeric, (g->>'client_spend')::numeric,
                (g->>'payment_verified')::boolean, coalesce(nullif(g->>'budget_type', ''), 'unknown'),
                (g->>'budget_min')::numeric, (g->>'budget_max')::numeric, coalesce(nullif(g->>'currency', ''), 'USD'),
                (g->>'posted_at')::timestamptz, (g->>'deadline_at')::timestamptz, (g->>'proposals_count')::int,
                (g->>'fit_score')::int, g->>'fit_notes', v_stage,
                case when p_import then g->>'proposal' end, case when p_import then (g->>'bid_amount')::numeric end,
                case when p_import then nullif(g->>'bid_type', '') end,
                case when p_import then (g->>'applied_at')::timestamptz end,
                case when p_import then g->>'application_ref' end,
                case when p_import then g->>'outcome_notes' end,
                case when p_import then (g->>'won_amount')::numeric end,
                g->>'source_key', p_import, me,
                case when p_import then coalesce((g->>'found_at')::timestamptz, now()) else now() end)
        returning id, ref into v_id, v_ref;
        perform public.log_activity(case when p_import then 'import_gig' else 'create_gig' end, 'gig', v_id, null,
          gig_code(v_ref) || ' ' || left(btrim(g->>'title'), 200),
          jsonb_strip_nulls(jsonb_build_object('platform', g->>'platform', 'url', g->>'url', 'stage', v_stage,
                                               'source', p_source, 'imported', p_import)));
        v_status := 'created'; n_new := n_new + 1;
      end if;
    exception when others then
      v_status := 'error'; v_err := sqlerrm; n_err := n_err + 1;
    end;
    results := results || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'row', i, 'status', v_status, 'gig_id', v_id, 'code', case when v_ref is not null then gig_code(v_ref) end,
      'duplicate_of', v_dup, 'error', v_err)));
  end loop;
  return jsonb_build_object('dry_run', p_dry_run, 'total', i, 'created', n_new, 'duplicates', n_dup,
                            'errors', n_err, 'results', results);
end $$;

-- Correct or fill in a gig's facts (not its stage, proposal or approval).
create or replace function public.update_gig(p_gig text, p_fields jsonb, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_gig_agent('gig_scout', 'gig_qualifier', 'gig_bidder', 'gig_lead');
  v_id uuid := public.find_gig(p_gig);
  allowed text[] := array['title','platform','url','external_id','category','description','skills','client_name',
    'client_country','client_rating','client_spend','payment_verified','budget_type','budget_min','budget_max',
    'currency','posted_at','deadline_at','proposals_count','fit_notes','source_key','outcome_notes'];
  k text; bad text[];
begin
  if v_id is null then raise exception 'Gig % not found', p_gig using errcode = '22023'; end if;
  select array_agg(x) into bad from jsonb_object_keys(coalesce(p_fields, '{}')) x where x <> all(allowed);
  if bad is not null then
    raise exception 'These fields cannot be changed here: % (allowed: %)', bad, allowed using errcode = '22023';
  end if;
  update gigs g set
    title = coalesce(nullif(btrim(p_fields->>'title'), ''), g.title),
    platform = case when p_fields ? 'platform' then lower(coalesce(nullif(p_fields->>'platform', ''), 'other')) else g.platform end,
    url = case when p_fields ? 'url' then p_fields->>'url' else g.url end,
    url_norm = case when p_fields ? 'url' then public.norm_url(p_fields->>'url') else g.url_norm end,
    external_id = case when p_fields ? 'external_id' then nullif(p_fields->>'external_id', '') else g.external_id end,
    category = coalesce(nullif(p_fields->>'category', ''), g.category),
    description = case when p_fields ? 'description' then p_fields->>'description' else g.description end,
    skills = case when jsonb_typeof(p_fields->'skills') = 'array'
                  then array(select jsonb_array_elements_text(p_fields->'skills')) else g.skills end,
    client_name = case when p_fields ? 'client_name' then p_fields->>'client_name' else g.client_name end,
    client_country = case when p_fields ? 'client_country' then p_fields->>'client_country' else g.client_country end,
    client_rating = case when p_fields ? 'client_rating' then (p_fields->>'client_rating')::numeric else g.client_rating end,
    client_spend = case when p_fields ? 'client_spend' then (p_fields->>'client_spend')::numeric else g.client_spend end,
    payment_verified = case when p_fields ? 'payment_verified' then (p_fields->>'payment_verified')::boolean else g.payment_verified end,
    budget_type = coalesce(nullif(p_fields->>'budget_type', ''), g.budget_type),
    budget_min = case when p_fields ? 'budget_min' then (p_fields->>'budget_min')::numeric else g.budget_min end,
    budget_max = case when p_fields ? 'budget_max' then (p_fields->>'budget_max')::numeric else g.budget_max end,
    currency = coalesce(nullif(p_fields->>'currency', ''), g.currency),
    posted_at = case when p_fields ? 'posted_at' then (p_fields->>'posted_at')::timestamptz else g.posted_at end,
    deadline_at = case when p_fields ? 'deadline_at' then (p_fields->>'deadline_at')::timestamptz else g.deadline_at end,
    proposals_count = case when p_fields ? 'proposals_count' then (p_fields->>'proposals_count')::int else g.proposals_count end,
    fit_notes = case when p_fields ? 'fit_notes' then p_fields->>'fit_notes' else g.fit_notes end,
    source_key = case when p_fields ? 'source_key' then p_fields->>'source_key' else g.source_key end,
    outcome_notes = case when p_fields ? 'outcome_notes' then p_fields->>'outcome_notes' else g.outcome_notes end
  where g.id = v_id;
  perform public.log_activity('update_gig', 'gig', v_id, null,
    (select gig_code(ref) from gigs where id = v_id) || ' updated' || coalesce(': ' || p_reason, ''),
    jsonb_build_object('fields', p_fields));
  return jsonb_build_object('gig_id', v_id, 'updated', (select array_agg(x) from jsonb_object_keys(p_fields) x));
end $$;

-- Qualifier: pass (→ qualified) or drop (→ passed) a found gig.
create or replace function public.qualify_gig(p_gig text, p_passes boolean, p_fit_score int, p_notes text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_gig_agent('gig_qualifier', 'gig_lead');
  v_id uuid := public.find_gig(p_gig); v_g gigs;
begin
  select * into v_g from gigs where id = v_id;
  if v_g.id is null then raise exception 'Gig % not found', p_gig using errcode = '22023'; end if;
  if v_g.stage <> 'found' then
    raise exception '% is %, not found: only new gigs are qualified', gig_code(v_g.ref), v_g.stage using errcode = '22023';
  end if;
  if nullif(btrim(p_notes), '') is null then raise exception 'Say why (p_notes)' using errcode = '22023'; end if;
  update gigs set fit_score = p_fit_score, fit_notes = p_notes where id = v_id;
  perform public.gig_move(v_id, case when p_passes then 'qualified' else 'passed' end::gig_stage,
    gig_code(v_g.ref) || case when p_passes then ' qualified (' || coalesce(p_fit_score::text, '?') || '/100)' else ' passed' end,
    jsonb_build_object('notes', p_notes, 'fit_score', p_fit_score));
  return jsonb_build_object('gig_id', v_id, 'stage', case when p_passes then 'qualified' else 'passed' end);
end $$;

-- Bidder: write or revise the proposal. It then waits for Marvin.
create or replace function public.write_gig_proposal(p_gig text, p_proposal text, p_bid_amount numeric,
                                                     p_bid_type text default 'fixed') returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_gig_agent('gig_bidder', 'gig_lead');
  v_id uuid := public.find_gig(p_gig); v_g gigs;
begin
  select * into v_g from gigs where id = v_id;
  if v_g.id is null then raise exception 'Gig % not found', p_gig using errcode = '22023'; end if;
  if v_g.stage not in ('qualified', 'proposal_ready', 'approved') then
    raise exception '% is %: proposals are written for qualified gigs', gig_code(v_g.ref), v_g.stage using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_proposal, ''))) < 40 then
    raise exception 'The proposal is too short to send' using errcode = '22023';
  end if;
  if p_bid_type not in ('fixed', 'hourly') then raise exception 'p_bid_type is fixed or hourly' using errcode = '22023'; end if;
  update gigs set proposal = btrim(p_proposal), bid_amount = p_bid_amount, bid_type = p_bid_type,
                  approved_by = null, approved_at = null where id = v_id;
  perform public.gig_move(v_id, 'proposal_ready', gig_code(v_g.ref) || ' proposal ready for Marvin',
    jsonb_build_object('bid_amount', p_bid_amount, 'bid_type', p_bid_type, 'revision', v_g.proposal is not null));
  return jsonb_build_object('gig_id', v_id, 'stage', 'proposal_ready');
end $$;

-- Marvin (sole approver): approve the proposal, or send it back with a note.
create or replace function public.review_gig_proposal(p_gig text, p_approve boolean, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := public.find_gig(p_gig); v_g gigs;
begin
  if not public.is_owner() then
    raise exception 'Only Marvin approves gig proposals' using errcode = '42501';
  end if;
  select * into v_g from gigs where id = v_id;
  if v_g.id is null then raise exception 'Gig % not found', p_gig using errcode = '22023'; end if;
  if v_g.stage <> 'proposal_ready' then
    raise exception '% is %, not waiting for approval', gig_code(v_g.ref), v_g.stage using errcode = '22023';
  end if;
  if not p_approve and nullif(btrim(p_note), '') is null then
    raise exception 'Say what to change (p_note)' using errcode = '22023';
  end if;
  update gigs set review_note = p_note,
                  approved_by = case when p_approve then 'marvin' end,
                  approved_at = case when p_approve then now() end where id = v_id;
  perform public.gig_move(v_id, case when p_approve then 'approved' else 'qualified' end::gig_stage,
    gig_code(v_g.ref) || case when p_approve then ' proposal approved' else ' proposal sent back' end,
    jsonb_strip_nulls(jsonb_build_object('note', p_note)));
  return jsonb_build_object('gig_id', v_id, 'stage', case when p_approve then 'approved' else 'qualified' end);
end $$;

-- Bidder: record that the approved proposal was submitted on the platform.
create or replace function public.mark_gig_applied(p_gig text, p_application_ref text default null,
                                                   p_applied_at timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_gig_agent('gig_bidder', 'gig_lead');
  v_id uuid := public.find_gig(p_gig); v_g gigs;
begin
  select * into v_g from gigs where id = v_id;
  if v_g.id is null then raise exception 'Gig % not found', p_gig using errcode = '22023'; end if;
  if v_g.stage <> 'approved' or v_g.approved_at is null then
    raise exception '% is not approved: Marvin approves the proposal before it is sent', gig_code(v_g.ref)
      using errcode = '42501';
  end if;
  update gigs set applied_at = p_applied_at, application_ref = p_application_ref where id = v_id;
  perform public.gig_move(v_id, 'applied', gig_code(v_g.ref) || ' applied',
    jsonb_strip_nulls(jsonb_build_object('application_ref', p_application_ref)));
  return jsonb_build_object('gig_id', v_id, 'stage', 'applied');
end $$;

-- After applying: interviewing, won or lost. Before applying: passed (drop it).
create or replace function public.set_gig_outcome(p_gig text, p_stage text, p_note text, p_won_amount numeric default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_gig_agent('gig_qualifier', 'gig_bidder', 'gig_lead');
  v_id uuid := public.find_gig(p_gig); v_g gigs; v_to gig_stage;
begin
  select * into v_g from gigs where id = v_id;
  if v_g.id is null then raise exception 'Gig % not found', p_gig using errcode = '22023'; end if;
  if p_stage not in ('interviewing', 'won', 'lost', 'passed') then
    raise exception 'p_stage is interviewing, won, lost or passed' using errcode = '22023';
  end if;
  v_to := p_stage::gig_stage;
  if v_to in ('interviewing', 'won', 'lost') and v_g.stage not in ('applied', 'interviewing') then
    raise exception '% is %: only applied gigs can be %', gig_code(v_g.ref), v_g.stage, p_stage using errcode = '22023';
  end if;
  if v_to = 'passed' and v_g.stage not in ('found', 'qualified', 'proposal_ready', 'approved') then
    raise exception '% is %: only gigs not yet applied for can be passed', gig_code(v_g.ref), v_g.stage using errcode = '22023';
  end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Say what happened (p_note)' using errcode = '22023'; end if;
  update gigs set outcome_notes = p_note, won_amount = coalesce(p_won_amount, won_amount) where id = v_id;
  perform public.gig_move(v_id, v_to, gig_code(v_g.ref) || ' ' || p_stage,
    jsonb_strip_nulls(jsonb_build_object('note', p_note, 'won_amount', p_won_amount)));
  return jsonb_build_object('gig_id', v_id, 'stage', p_stage);
end $$;

-- Log what happened on a gig (messages with the client, interviews, notes), live or from the past.
-- Up to 200 events; repeats are skipped. Mirrors import_history for the agency.
create or replace function public.log_gig_events(p_events jsonb, p_dry_run boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_gig_agent('gig_scout', 'gig_qualifier', 'gig_bidder', 'gig_lead');
  ev jsonb; i int := 0; v_gig uuid; v_kind text; v_at timestamptz; v_sum text; v_hash text;
  v_status text; v_err text; results jsonb := '[]'; n_ok int := 0; n_dup int := 0; n_err int := 0;
begin
  if p_events is null or jsonb_typeof(p_events) <> 'array' then
    raise exception 'p_events must be a JSON array' using errcode = '22023';
  end if;
  if jsonb_array_length(p_events) > 200 then
    raise exception 'At most 200 events per call (got %); split the list', jsonb_array_length(p_events) using errcode = '22023';
  end if;
  for ev in select * from jsonb_array_elements(p_events) loop
    i := i + 1; v_gig := null; v_err := null;
    begin
      if jsonb_typeof(ev) <> 'object' then raise exception 'event must be an object'; end if;
      v_gig := public.find_gig(coalesce(ev->>'gig', ev->>'gig_code', ev->>'url', ''));
      if v_gig is null then raise exception 'gig not found (give "gig": the GIG code or the job link)'; end if;
      v_kind := lower(coalesce(nullif(btrim(ev->>'kind'), ''), 'note'));
      if v_kind not in ('message', 'reply', 'call', 'interview', 'note', 'research', 'other') then
        raise exception 'unknown kind "%" (message, reply, call, interview, note, research or other)', v_kind;
      end if;
      v_sum := nullif(btrim(ev->>'summary'), '');
      if v_sum is null then raise exception 'summary is required'; end if;
      v_at := coalesce((ev->>'occurred_at')::timestamptz, now());
      if v_at > now() + interval '1 day' then raise exception 'occurred_at is in the future'; end if;
      v_hash := md5(concat_ws('|', 'gig', v_gig, v_kind, v_at, coalesce(ev->>'external_ref', v_sum)));
      if exists (select 1 from activity_log where payload->>'import_hash' = v_hash) then
        v_status := 'already_logged'; n_dup := n_dup + 1;
      else
        if not p_dry_run then
          insert into activity_log (agent_code, action, entity_type, entity_id, summary, payload, created_at, team)
          values (case when me in ('gig_lead', 'marvin') then coalesce(nullif(ev->>'agent', ''), me) else me end,
                  'gig_' || v_kind, 'gig', v_gig, left(v_sum, 1000),
                  jsonb_strip_nulls(jsonb_build_object('import_hash', v_hash, 'occurred_at', v_at, 'logged_by', me,
                    'channel', ev->>'channel', 'body', left(ev->>'body', 20000), 'outcome', ev->>'outcome',
                    'external_ref', ev->>'external_ref', 'thread_url', ev->>'thread_url')),
                  v_at, 'gigs');
        end if;
        v_status := 'logged'; n_ok := n_ok + 1;
      end if;
    exception when others then
      v_status := 'error'; v_err := sqlerrm; n_err := n_err + 1;
    end;
    results := results || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'row', i, 'status', v_status, 'gig_id', v_gig, 'error', v_err)));
  end loop;
  return jsonb_build_object('dry_run', p_dry_run, 'total', i, 'logged', n_ok, 'already_logged', n_dup,
                            'errors', n_err, 'results', results);
end $$;

create or replace function public.gig_metrics() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_gig_member() then
    raise exception 'Not a member of the gigs team' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'by_stage', (select coalesce(jsonb_object_agg(stage, n), '{}') from (select stage, count(*) n from gigs group by 1) s),
    'by_category', (select coalesce(jsonb_object_agg(category, n), '{}') from (select category, count(*) n from gigs group by 1) s),
    'awaiting_marvin', (select count(*) from gigs where stage = 'proposal_ready'),
    'approved_not_sent', (select count(*) from gigs where stage = 'approved'),
    'found_last_7d', (select count(*) from gigs where created_at > now() - interval '7 days' and not imported),
    'applied_last_30d', (select count(*) from gigs where applied_at > now() - interval '30 days'),
    'won', (select count(*) from gigs where stage = 'won'),
    'won_value', (select coalesce(sum(won_amount), 0) from gigs where stage = 'won'),
    'win_rate', (select round(100.0 * count(*) filter (where stage = 'won')
                         / nullif(count(*) filter (where stage in ('won', 'lost')), 0), 1) from gigs));
end $$;

do $$
declare f text;
begin
  foreach f in array array[
    'create_gigs_bulk(jsonb, boolean, boolean, text)', 'update_gig(text, jsonb, text)',
    'qualify_gig(text, boolean, integer, text)', 'write_gig_proposal(text, text, numeric, text)',
    'review_gig_proposal(text, boolean, text)', 'mark_gig_applied(text, text, timestamptz)',
    'set_gig_outcome(text, text, text, numeric)', 'log_gig_events(jsonb, boolean)', 'gig_metrics()',
    'current_team()', 'is_gig_member()', 'find_gig(text)', 'require_gig_agent(text[])', 'can_see_channel(text)']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- ---- keep the gigs team out of the agency API ------------------------------------
-- PostgREST runs this before every API request. A gigs agent may call only the
-- gigs, chat and identity functions; everything else is refused before it runs.
create or replace function public.api_pre_request() returns void
language plpgsql stable security definer set search_path = public as $$
declare v_path text := coalesce(current_setting('request.path', true), '');
begin
  if v_path like '/rpc/%' and coalesce(public.current_team() = 'gigs', false)
     and split_part(substr(v_path, 6), '?', 1) not in (
       'create_gigs_bulk', 'update_gig', 'qualify_gig', 'write_gig_proposal', 'mark_gig_applied',
       'set_gig_outcome', 'log_gig_events', 'gig_metrics', 'post_message', 'read_messages',
       'list_channels', 'current_agent', 'current_team') then
    raise exception 'The gigs team cannot use %: it belongs to the agency workspace', substr(v_path, 6)
      using errcode = '42501';
  end if;
end $$;
-- Signed-in requests only: anonymous API calls are refused anyway (nothing in
-- public is executable by anon), so for them the check itself is refused.
revoke all on function public.api_pre_request() from public, anon;
grant execute on function public.api_pre_request() to authenticated, service_role;

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'authenticator') then
    alter role authenticator set pgrst.db_pre_request = 'public.api_pre_request';
    perform pg_notify('pgrst', 'reload config');
  end if;
end $$;
