-- =============================================================================
-- Squad CRM — 20261212000016: Jordan's flow never dead-ends
-- Master prompt 12 Dec 2026: §5.B1 one follow-up, §5.B2 revise rejected
-- drafts, §5.B3 48-hour review window, §5.B8 UAE email drafts held, §5.B9
-- free-mail flags, §5.B10 city lanes, reply outcomes (change-list 17t).
--
-- Rules kept: nothing is sent automatically; every follow-up is its own draft
-- that Marvin approves in a batch; a reminder never changes a batch's status
-- and is never approval; log_reply keeps p_hand_to_quinn default ON.
-- Holidays: the market_holidays table starts EMPTY (OWNER ACTION NEEDED:
-- Marvin enters the legal holidays he wants skipped). Business days skip
-- weekends plus whatever is in that table; nothing is guessed.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Columns
-- -----------------------------------------------------------------------------
alter table public.outreach_drafts
  add column if not exists version          int not null default 1 check (version >= 1),
  add column if not exists revision_of      uuid references public.outreach_drafts(id) on delete set null,
  add column if not exists marvin_feedback  text,          -- Marvin's note on the rejected version, carried forward
  add column if not exists revision_note    text,          -- what Jordan changed
  add column if not exists touch_number     smallint not null default 1 check (touch_number between 1 and 4),
  add column if not exists touch_type       text not null default 'first_touch'
                                             check (touch_type in ('first_touch', 'follow_up')),
  add column if not exists follow_up_of     uuid references public.outreach_drafts(id) on delete set null,
  add column if not exists follow_up_due_on date;
create unique index if not exists outreach_drafts_one_revision_idx
  on public.outreach_drafts (revision_of) where revision_of is not null;
create index if not exists outreach_drafts_follow_up_of_idx on public.outreach_drafts (follow_up_of) where follow_up_of is not null;

alter table public.approval_batches
  add column if not exists review_due_at    timestamptz,
  add column if not exists reminder_sent_at timestamptz,
  add column if not exists reminder_by      text references public.agents(code);
update public.approval_batches b set review_due_at = b.submitted_at + make_interval(hours => s.review_window_hours)
  from public.outreach_settings s where b.review_due_at is null;

create or replace function public.set_review_due() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.review_due_at := coalesce(new.review_due_at,
    new.submitted_at + make_interval(hours => (select review_window_hours from public.outreach_settings where id)));
  return new;
end $$;
drop trigger if exists set_review_due on public.approval_batches;
create trigger set_review_due before insert on public.approval_batches for each row execute function public.set_review_due();

-- free-mail flag (a review warning for Marvin, never a block)
alter table public.contacts
  add column if not exists email_is_freemail boolean generated always as (
    split_part(lower(trim(coalesce(email, ''))), '@', 2) in (
      'gmail.com', 'googlemail.com', 'yahoo.com', 'yahoo.co.uk', 'yahoo.com.mx', 'ymail.com', 'rocketmail.com',
      'outlook.com', 'hotmail.com', 'hotmail.co.uk', 'live.com', 'msn.com', 'aol.com', 'icloud.com', 'me.com',
      'mac.com', 'proton.me', 'protonmail.com', 'gmx.com', 'mail.com', 'zoho.com', 'yandex.com')) stored;

-- city lanes (Mondays: US + Dubai; Fridays: UK)
alter table public.leads add column if not exists city_lane text
  check (city_lane in ('Houston', 'NYC', 'LA', 'Miami', 'Dubai', 'London', 'Manchester', 'Edinburgh'));
create index if not exists leads_city_lane_idx on public.leads (city_lane) where city_lane is not null;

create or replace function public.city_lane_info(p_lane text) returns jsonb
language sql immutable as $$
  select case p_lane
    when 'Houston' then '{"market": "US", "day": "Monday"}' when 'NYC' then '{"market": "US", "day": "Monday"}'
    when 'LA' then '{"market": "US", "day": "Monday"}' when 'Miami' then '{"market": "US", "day": "Monday"}'
    when 'Dubai' then '{"market": "AE", "day": "Monday"}'
    when 'London' then '{"market": "UK", "day": "Friday"}' when 'Manchester' then '{"market": "UK", "day": "Friday"}'
    when 'Edinburgh' then '{"market": "UK", "day": "Friday"}'
  end::jsonb
$$;

-- proposes lanes from the city text; writes nothing (Marvin/Top G review, then set_city_lane)
create or replace function public.city_lane_suggestions() returns table (lead_id uuid, city text, market text, suggested_lane text)
language sql stable security definer set search_path = public as $$
  select l.id, c.city, l.market_code,
         case lower(trim(c.city))
           when 'houston' then 'Houston' when 'new york' then 'NYC' when 'new york city' then 'NYC' when 'nyc' then 'NYC'
           when 'brooklyn' then 'NYC' when 'manhattan' then 'NYC' when 'queens' then 'NYC'
           when 'los angeles' then 'LA' when 'la' then 'LA' when 'miami' then 'Miami' when 'dubai' then 'Dubai'
           when 'london' then 'London' when 'manchester' then 'Manchester' when 'edinburgh' then 'Edinburgh' end
    from public.leads l join public.companies c on c.id = l.company_id
   where l.city_lane is null and public.is_member()
     and lower(trim(c.city)) in ('houston', 'new york', 'new york city', 'nyc', 'brooklyn', 'manhattan', 'queens',
                                 'los angeles', 'la', 'miami', 'dubai', 'london', 'manchester', 'edinburgh')
$$;

create or replace function public.set_city_lane(p_lead_id uuid, p_lane text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('hunter', 'top_g'); v_market text; v_info jsonb;
begin
  v_info := public.city_lane_info(p_lane);
  if p_lane is not null and v_info is null then
    raise exception 'Unknown city lane "%" (Houston, NYC, LA, Miami, Dubai, London, Manchester, Edinburgh)', p_lane;
  end if;
  select coalesce(l.market_code, c.market_code) into v_market
    from public.leads l join public.companies c on c.id = l.company_id where l.id = p_lead_id;
  if not found then raise exception 'Lead % not found', p_lead_id; end if;
  if v_info is not null and v_market is not null and v_market <> v_info->>'market' then
    raise exception 'Lane % is a % lane but this lead is market %', p_lane, v_info->>'market', v_market;
  end if;
  update public.leads set city_lane = p_lane where id = p_lead_id;
  perform public.log_activity('set_city_lane', 'lead', p_lead_id, p_lead_id,
    format('%s lane: %s', public._lead_name(p_lead_id), coalesce(p_lane, 'none')), jsonb_build_object('lane', p_lane));
  return jsonb_build_object('status', 'ok', 'lead_id', p_lead_id, 'city_lane', p_lane, 'day', v_info->>'day');
end $$;

-- -----------------------------------------------------------------------------
-- Business days (weekends + Marvin's holiday table)
-- -----------------------------------------------------------------------------
create table if not exists public.market_holidays (
  market_code text not null references public.markets(code),
  day         date not null,
  name        text not null,
  added_by    text references public.agents(code),
  primary key (market_code, day)
);
alter table public.market_holidays enable row level security;
revoke all on public.market_holidays from anon;
drop policy if exists market_holidays_read on public.market_holidays;
create policy market_holidays_read on public.market_holidays for select to authenticated using (public.is_member());
drop policy if exists market_holidays_owner_write on public.market_holidays;
create policy market_holidays_owner_write on public.market_holidays for all to authenticated
  using (public.is_owner()) with check (public.is_owner());
grant select on public.market_holidays to authenticated;
grant insert, update, delete on public.market_holidays to authenticated;

create or replace function public.add_business_days(p_from date, p_days int, p_market text default null) returns date
language plpgsql stable security definer set search_path = public as $$
declare d date := p_from; n int := 0;
begin
  if p_days < 0 then raise exception 'p_days must be >= 0'; end if;
  while n < p_days loop
    d := d + 1;
    if extract(isodow from d) < 6
       and not exists (select 1 from public.market_holidays h where h.market_code = p_market and h.day = d) then
      n := n + 1;
    end if;
  end loop;
  return d;
end $$;

-- -----------------------------------------------------------------------------
-- Owner notifications (e.g. an interested reply); Marvin reads and clears
-- -----------------------------------------------------------------------------
create table if not exists public.owner_notifications (
  id         uuid primary key default gen_random_uuid(),
  kind       text not null,
  lead_id    uuid references public.leads(id) on delete cascade,
  message    text not null,
  created_by text references public.agents(code),
  created_at timestamptz not null default now(),
  read_at    timestamptz
);
alter table public.owner_notifications enable row level security;
revoke all on public.owner_notifications from anon;
drop policy if exists owner_notifications_read on public.owner_notifications;
create policy owner_notifications_read on public.owner_notifications for select to authenticated using (public.is_member());
drop policy if exists owner_notifications_owner_update on public.owner_notifications;
create policy owner_notifications_owner_update on public.owner_notifications for update to authenticated
  using (public.is_owner()) with check (public.is_owner());
grant select, update on public.owner_notifications to authenticated;

-- -----------------------------------------------------------------------------
-- Draft insert rules: one first touch per lead; UAE email drafts are held
-- -----------------------------------------------------------------------------
create or replace function public.guard_draft_touch() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_market text; v_rule record;
begin
  if new.touch_type = 'first_touch' and exists (
       select 1 from public.outreach_drafts d
        where d.lead_id = new.lead_id and d.status = 'sent' and d.touch_type = 'first_touch') then
    raise exception 'This lead was already contacted: write a follow-up with create_follow_up (one, value-adding, after the due date)'
      using errcode = '42501';
  end if;
  select coalesce(l.market_code, c.market_code) into v_market
    from public.leads l join public.companies c on c.id = l.company_id where l.id = new.lead_id;
  select * into v_rule from public.market_outreach_rules where market_code = v_market and channel = new.channel;
  if v_market = 'AE' and new.channel = 'email' and coalesce(v_rule.owner_decision_status, 'undecided') = 'undecided' then
    new.on_hold := true;
    new.hold_reason := 'UAE cold email undecided';
  end if;
  return new;
end $$;
drop trigger if exists guard_draft_touch on public.outreach_drafts;
create trigger guard_draft_touch before insert on public.outreach_drafts for each row execute function public.guard_draft_touch();

-- "just checking in" is never a follow-up
create or replace function public.is_empty_follow_up(p_body text) returns boolean
language sql immutable as $$
  select coalesce(p_body, '') ~* '(just\s+(checking|following|circling|bumping)|checking\s+in\b|bump(ing)?\s+this|following\s+up\s+on\s+my\s+(last|previous|earlier)|did\s+you\s+(get|see)\s+my|any\s+(update|thoughts)\s*\?)'
$$;

-- follow-ups: only when due, only one, never batched before the due date
create or replace function public.guard_follow_up_outreach() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.touch_type = 'follow_up' and new.status in ('in_batch', 'approved', 'sent')
     and new.status is distinct from old.status then
    if exists (select 1 from public.leads where id = new.lead_id and stage <> 'sent') then
      raise exception 'Follow-up % cannot go ahead: the lead is no longer waiting (it replied or moved on)', new.id
        using errcode = '42501';
    end if;
    if new.follow_up_due_on is not null and current_date < new.follow_up_due_on then
      raise exception 'Follow-up % is not due until %', new.id, new.follow_up_due_on using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists guard_follow_up_outreach on public.outreach_drafts;
create trigger guard_follow_up_outreach before update of status on public.outreach_drafts
  for each row execute function public.guard_follow_up_outreach();

-- -----------------------------------------------------------------------------
-- B2: revise a rejected draft (version N+1, Marvin's feedback carried)
-- -----------------------------------------------------------------------------
create or replace function public.revise_draft(p_draft_id uuid, p_body text, p_note text,
                                               p_subject text default null, p_recipient text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('jordan'); d record; v_id uuid; v_blockers text[]; v_recipient text; v_kind text;
begin
  select * into d from public.outreach_drafts where id = p_draft_id for update;
  if d is null then raise exception 'Draft % not found', p_draft_id; end if;
  if d.status <> 'rejected' then
    raise exception 'Only a rejected draft can be revised (this one is %). Pending drafts can be edited in place.', d.status;
  end if;
  if coalesce(trim(p_body), '') = '' then raise exception 'p_body is required'; end if;
  if coalesce(trim(p_note), '') = '' then raise exception 'p_note is required: say what changed after Marvin''s feedback'; end if;
  if exists (select 1 from public.outreach_drafts where revision_of = p_draft_id) then
    raise exception 'Draft % already has a revision: revise the newest version', p_draft_id;
  end if;
  if d.reviewer_note = 'Do not contact' or jsonb_array_length(public.lead_dnc_matches(d.lead_id)) > 0 then
    raise exception 'This lead is on the do-not-contact list: no revision';
  end if;
  v_blockers := public.drafting_blockers(d.lead_id);
  if cardinality(v_blockers) > 0 then
    raise exception 'Cannot revise for this lead: %', array_to_string(v_blockers, '; ');
  end if;
  v_recipient := coalesce(nullif(trim(coalesce(p_recipient, '')), ''), d.recipient);
  v_kind := public.recipient_kind(v_recipient);
  if v_kind is null then raise exception 'p_recipient "%" is not an email, @handle, http(s) URL or phone number', v_recipient; end if;
  if d.channel::text = 'email' and v_kind <> 'email' then
    raise exception 'An email draft needs an email address as recipient (got %)', v_kind;
  end if;

  insert into public.outreach_drafts (lead_id, channel, subject, body, language, personalisation, status, created_by,
                                      recipient, recipient_kind, evidence, version, revision_of, marvin_feedback,
                                      revision_note, touch_number, touch_type, follow_up_of, follow_up_due_on)
  values (d.lead_id, d.channel, coalesce(p_subject, d.subject), p_body, d.language, d.personalisation, 'ready', me,
          v_recipient, v_kind, d.evidence, d.version + 1, d.id, d.reviewer_note, p_note,
          d.touch_number, d.touch_type, d.follow_up_of, d.follow_up_due_on)
  returning id into v_id;

  perform public.log_activity('revise_draft', 'draft', v_id, d.lead_id,
    format('Draft v%s for %s after Marvin''s feedback', d.version + 1, public._lead_name(d.lead_id)),
    jsonb_build_object('revision_of', d.id, 'note', p_note, 'marvin_feedback', d.reviewer_note));
  return jsonb_build_object('status', 'ready', 'draft_id', v_id, 'version', d.version + 1, 'revision_of', d.id,
                            'marvin_feedback', d.reviewer_note);
end $$;

-- -----------------------------------------------------------------------------
-- B1: follow-ups
-- -----------------------------------------------------------------------------
create or replace function public.follow_ups_due(p_within_days int default 0)
returns table (lead_id uuid, business text, first_touch_id uuid, channel outreach_channel, recipient text,
               sent_at timestamptz, due_on date, follow_up_draft_id uuid, follow_up_status draft_status)
language sql stable security definer set search_path = public as $$
  select l.id, public._lead_name(l.id), d.id, d.channel, d.recipient, d.sent_at, d.follow_up_due_on, f.id, f.status
    from public.outreach_drafts d
    join public.leads l on l.id = d.lead_id
    left join lateral (select x.id, x.status from public.outreach_drafts x
                        where x.follow_up_of = d.id and x.status <> 'rejected'
                        order by x.created_at desc limit 1) f on true
   where public.is_member()
     and d.touch_type = 'first_touch' and d.status = 'sent'
     and l.stage = 'sent' and not l.on_hold and not public.lead_is_frozen(l.id)
     and jsonb_array_length(public.lead_dnc_matches(l.id)) = 0
     and d.follow_up_due_on is not null and d.follow_up_due_on <= current_date + greatest(p_within_days, 0)
     and (select count(*) from public.outreach_drafts s where s.follow_up_of = d.id and s.status = 'sent')
         < (select max_follow_ups from public.outreach_settings where id)
   order by d.follow_up_due_on, l.id
$$;

create or replace function public.create_follow_up(p_first_touch_id uuid, p_body text, p_subject text default null,
                                                   p_personalisation text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('jordan'); d record; l record; v_id uuid; v_blockers text[]; v_max int; v_done int;
begin
  select * into d from public.outreach_drafts where id = p_first_touch_id;
  if d is null then raise exception 'Draft % not found', p_first_touch_id; end if;
  if d.touch_type <> 'first_touch' or d.status <> 'sent' then
    raise exception 'A follow-up needs a first touch that was sent (this draft is % / %)', d.touch_type, d.status;
  end if;
  select * into l from public.leads where id = d.lead_id;
  if l.stage <> 'sent' then
    raise exception 'No follow-up: the lead is at % (only leads still waiting after a send get one)', l.stage;
  end if;
  if coalesce(trim(p_body), '') = '' then raise exception 'p_body is required'; end if;
  if public.is_empty_follow_up(p_body) then
    raise exception 'A follow-up must add value (a finding, an idea, a proof): never "just checking in"';
  end if;
  select max_follow_ups into v_max from public.outreach_settings where id;
  select count(*) into v_done from public.outreach_drafts where follow_up_of = d.id and status <> 'rejected';
  if v_done >= v_max then
    raise exception 'Follow-up limit reached (% per lead, Marvin''s rule). Revise the rejected one instead if needed.', v_max;
  end if;
  if jsonb_array_length(public.lead_dnc_matches(d.lead_id)) > 0 then
    raise exception 'This contact is on the do-not-contact list: no follow-up';
  end if;
  v_blockers := public.drafting_blockers(d.lead_id);
  if cardinality(v_blockers) > 0 then raise exception 'Cannot draft for this lead: %', array_to_string(v_blockers, '; '); end if;

  insert into public.outreach_drafts (lead_id, channel, subject, body, language, personalisation, status, created_by,
                                      recipient, recipient_kind, touch_number, touch_type, follow_up_of, follow_up_due_on)
  values (d.lead_id, d.channel, coalesce(p_subject, case when d.subject is not null then 'Re: ' || d.subject end), p_body,
          d.language, p_personalisation, 'ready', me, d.recipient, d.recipient_kind, v_done + 2, 'follow_up', d.id,
          d.follow_up_due_on)
  returning id into v_id;
  perform public.log_activity('create_follow_up', 'draft', v_id, d.lead_id,
    format('Follow-up drafted for %s (due %s, Marvin approves it separately)', public._lead_name(d.lead_id), d.follow_up_due_on),
    jsonb_build_object('follow_up_of', d.id, 'due_on', d.follow_up_due_on));
  return jsonb_build_object('status', 'ready', 'draft_id', v_id, 'due_on', d.follow_up_due_on,
                            'awaiting', 'Marvin approves this follow-up in its own batch');
end $$;

-- log_send: the follow-up date is 10 business days in the lead's market, not 3 calendar days
create or replace function public.log_send(p_draft_id uuid, p_external_ref text default null, p_sent_at timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('jordan'); d record; v_stage pipeline_stage; v_dnc jsonb; v_market text; v_due date;
begin
  select * into d from public.outreach_drafts where id = p_draft_id for update;
  if d is null then raise exception 'Draft % not found', p_draft_id; end if;
  if d.status <> 'approved' then
    raise exception 'Draft is "%" — only drafts Marvin approved in a batch can be sent', d.status;
  end if;
  select stage into v_stage from public.leads where id = d.lead_id;
  if v_stage in ('lost', 'do_not_contact') then
    raise exception 'Lead is %: do not send. If a message already went out, call raise_escalation.', v_stage;
  end if;
  v_dnc := public.lead_dnc_matches(d.lead_id);
  if jsonb_array_length(v_dnc) > 0 then
    raise exception 'This contact is on the do-not-contact list (%): do not send. If a message already went out, call raise_escalation.', v_dnc;
  end if;

  select coalesce(l.market_code, c.market_code) into v_market
    from public.leads l join public.companies c on c.id = l.company_id where l.id = d.lead_id;
  if d.touch_type = 'first_touch' then
    v_due := public.add_business_days(coalesce(p_sent_at, now())::date, 10, v_market);
  end if;

  update public.outreach_drafts set status = 'sent', sent_by = me, sent_at = coalesce(p_sent_at, now()),
         external_ref = p_external_ref, follow_up_due_on = coalesce(v_due, follow_up_due_on) where id = p_draft_id;

  perform public._move_stage(d.lead_id, 'sent', format('Outreach sent via %s', d.channel));
  if v_stage in ('approved', 'sent') then
    if d.touch_type = 'first_touch' then
      update public.leads set next_action = 'One value-adding follow-up if no reply (Marvin approves it)',
             next_action_at = v_due::timestamptz where id = d.lead_id;
    else
      update public.leads set next_action = 'Follow-up sent: no more touches unless they reply', next_action_at = null
       where id = d.lead_id;
    end if;
  end if;

  perform public.log_activity('log_send', 'draft', p_draft_id, d.lead_id,
    format('Sent %s outreach to %s', d.channel, public._lead_name(d.lead_id)),
    jsonb_build_object('external_ref', p_external_ref, 'touch', d.touch_type, 'follow_up_due_on', v_due));
  return jsonb_build_object('status', 'sent', 'draft_id', p_draft_id, 'lead_id', d.lead_id, 'follow_up_due_on', v_due);
end $$;

-- -----------------------------------------------------------------------------
-- Reply outcomes (p_hand_to_quinn stays default ON)
-- -----------------------------------------------------------------------------
drop function if exists public.log_reply(uuid, text, outreach_channel, boolean);
create or replace function public.log_reply(p_lead_id uuid, p_summary text, p_channel outreach_channel default null,
                                            p_hand_to_quinn boolean default true,
                                            p_outcome text default null,      -- interested | not_now | no | unsubscribe
                                            p_thread_url text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('jordan', 'quinn'); v_stage pipeline_stage; v_after pipeline_stage;
        v_last record; v_kind dnc_kind; v_cancelled int := 0; v_dnc jsonb;
begin
  if p_outcome is not null and p_outcome not in ('interested', 'not_now', 'no', 'unsubscribe') then
    raise exception 'p_outcome must be interested, not_now, no or unsubscribe';
  end if;
  if p_thread_url is not null and p_thread_url !~* '^https?://' then
    raise exception 'p_thread_url must be an http(s) link';
  end if;
  select stage into v_stage from public.leads where id = p_lead_id;
  if v_stage is null then raise exception 'Lead % not found', p_lead_id; end if;
  if v_stage = 'do_not_contact' then
    raise exception 'Lead is on the do-not-contact list: do not reply. Call raise_escalation if they contacted us again.';
  end if;

  perform public._move_stage(p_lead_id, 'replied', 'Prospect replied: ' || left(p_summary, 120));
  select stage into v_after from public.leads where id = p_lead_id;

  -- a reply ends the follow-up: unsent follow-ups are cancelled
  perform set_config('squad.dnc_cleanup', 'on', true);
  update public.outreach_drafts set status = 'rejected', reviewer_note = 'Cancelled: the prospect replied'
   where lead_id = p_lead_id and touch_type = 'follow_up' and status in ('draft', 'ready', 'in_batch', 'approved');
  get diagnostics v_cancelled = row_count;
  perform set_config('squad.dnc_cleanup', '', true);

  if p_outcome in ('no', 'unsubscribe') then
    select recipient, recipient_kind into v_last from public.outreach_drafts
     where lead_id = p_lead_id and status = 'sent' order by sent_at desc nulls last limit 1;
    v_kind := case v_last.recipient_kind when 'email' then 'email' when 'phone' then 'phone'
                                         when 'handle' then 'instagram' end::dnc_kind;
    if v_kind is not null then
      v_dnc := public.add_do_not_contact(v_kind, v_last.recipient,
                 case p_outcome when 'unsubscribe' then 'Asked to unsubscribe' else 'Said no' end, p_lead_id);
    else
      v_dnc := public.add_do_not_contact('business', public._lead_name(p_lead_id),
                 case p_outcome when 'unsubscribe' then 'Asked to unsubscribe' else 'Said no' end, p_lead_id);
    end if;
    select stage into v_after from public.leads where id = p_lead_id;
  elsif p_outcome = 'interested' then
    insert into public.owner_notifications (kind, lead_id, message, created_by)
    values ('interested_reply', p_lead_id, format('%s is interested: %s', public._lead_name(p_lead_id), left(p_summary, 200)), me);
  end if;

  if p_hand_to_quinn and v_after = 'replied' and coalesce(p_outcome, '') not in ('no', 'unsubscribe') then
    update public.leads set owner_agent = 'quinn', next_action = 'Start discovery', next_action_at = now()
     where id = p_lead_id;
  end if;
  perform public.log_activity('log_reply', 'lead', p_lead_id, p_lead_id,
    format('%s replied%s%s', public._lead_name(p_lead_id), coalesce(' via ' || p_channel::text, ''),
           coalesce(' (' || p_outcome || ')', '')),
    jsonb_build_object('summary', p_summary, 'stage', v_after, 'outcome', p_outcome, 'thread_url', p_thread_url,
                       'follow_ups_cancelled', v_cancelled));
  return jsonb_build_object('status', 'replied', 'lead_id', p_lead_id, 'stage', v_after, 'outcome', p_outcome,
    'follow_ups_cancelled', v_cancelled,
    'owner', case when p_hand_to_quinn and v_after = 'replied' and coalesce(p_outcome, '') not in ('no', 'unsubscribe')
                  then 'quinn' end,
    'message', case when v_after <> 'replied' then format('Reply logged; lead is now %s.', v_after) end);
end $$;

-- -----------------------------------------------------------------------------
-- B3: one reminder per overdue batch (never a status change, never approval)
-- -----------------------------------------------------------------------------
create or replace function public.mark_batch_reminded(p_batch_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('top_g'); b record;
begin
  select * into b from public.approval_batches where id = p_batch_id for update;
  if b is null then raise exception 'Batch % not found', p_batch_id; end if;
  if b.status <> 'pending' then raise exception 'Batch #% is already decided', b.ref; end if;
  if b.review_due_at > now() then raise exception 'Batch #% is not overdue until %', b.ref, b.review_due_at; end if;
  if b.reminder_sent_at is not null then
    return jsonb_build_object('status', 'already_reminded', 'batch_ref', b.ref, 'reminder_sent_at', b.reminder_sent_at);
  end if;
  update public.approval_batches set reminder_sent_at = now(), reminder_by = me where id = p_batch_id;
  perform public.log_activity('mark_batch_reminded', 'batch', p_batch_id, null,
    format('Reminder for batch #%s (overdue since %s). Still pending: a reminder is never approval.', b.ref, b.review_due_at), '{}');
  return jsonb_build_object('status', 'reminded', 'batch_ref', b.ref, 'still', 'pending');
end $$;

-- review warnings Marvin sees next to a draft (never blocks)
create or replace function public.draft_review_warnings(p_draft_id uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select array_remove(array[
    case when k.email_is_freemail or split_part(lower(d.recipient), '@', 2) in ('gmail.com', 'yahoo.com', 'outlook.com', 'hotmail.com',
                                                                                  'aol.com', 'icloud.com', 'live.com')
         then 'free-mail address (gmail/yahoo/outlook…): Marvin decides if this is the business''s real inbox' end,
    case when d.revision_of is not null then format('revision v%s: Marvin''s earlier feedback was "%s"', d.version, d.marvin_feedback) end,
    case when d.touch_type = 'follow_up' then format('follow-up (due %s): separate approval', d.follow_up_due_on) end,
    case when l.proof_level = 'LOOSE' then 'Hunter''s evidence is LOOSE' end
  ], null)
    from public.outreach_drafts d
    join public.leads l on l.id = d.lead_id
    left join public.contacts k on k.id = l.contact_id
   where d.id = p_draft_id and public.is_member()
$$;

-- -----------------------------------------------------------------------------
-- Readiness report: add overdue reviews, due follow-ups and owner notifications
-- -----------------------------------------------------------------------------
create or replace function public.pipeline_flow() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when not public.is_member() then null else jsonb_build_object(
    'batches_overdue', coalesce((select jsonb_agg(jsonb_build_object('batch_ref', ref, 'due', review_due_at,
                                                                     'reminded', reminder_sent_at is not null) order by review_due_at)
                                   from public.approval_batches where status = 'pending' and review_due_at < now()), '[]'),
    'follow_ups_due', (select count(*) from public.follow_ups_due(0) where follow_up_draft_id is null),
    'follow_ups_due_this_week', (select count(*) from public.follow_ups_due(7) where follow_up_draft_id is null),
    'rejected_awaiting_revision', (select count(*) from public.outreach_drafts d
                                    where d.status = 'rejected' and coalesce(d.reviewer_note, '') not like 'Cancelled%'
                                      and coalesce(d.reviewer_note, '') <> 'Do not contact'
                                      and not exists (select 1 from public.outreach_drafts r where r.revision_of = d.id)),
    'owner_notifications_unread', (select count(*) from public.owner_notifications where read_at is null),
    'leads_without_lane', (select count(*) from public.city_lane_suggestions())
  ) end
$$;

-- -----------------------------------------------------------------------------
-- Grants
-- -----------------------------------------------------------------------------
revoke execute on function public.set_review_due(), public.guard_draft_touch(), public.guard_follow_up_outreach()
  from public, anon, authenticated;
grant execute on function
  public.city_lane_info(text), public.city_lane_suggestions(), public.set_city_lane(uuid, text),
  public.add_business_days(date, int, text), public.is_empty_follow_up(text),
  public.revise_draft(uuid, text, text, text, text), public.follow_ups_due(int),
  public.create_follow_up(uuid, text, text, text),
  public.log_send(uuid, text, timestamptz),
  public.log_reply(uuid, text, outreach_channel, boolean, text, text),
  public.mark_batch_reminded(uuid), public.draft_review_warnings(uuid), public.pipeline_flow()
to authenticated, service_role;
