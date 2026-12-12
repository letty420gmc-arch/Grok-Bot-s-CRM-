-- =============================================================================
-- Squad CRM — 20261212000015: send-safety gates (nothing leaves unchecked)
-- Master prompt 12 Dec 2026: §4.A2 placeholders, §4.A3 evidence labels,
-- §5.A2/A3 freshness, §5.B4 sending switch, §5.B8 country rules (UK PECR,
-- UAE undecided, US CAN-SPAM, never Australia), §5.D1 company profile, §6.1.
--
-- Drafting stays open (Jordan can keep loading pending drafts). Every gate
-- below applies when a draft is BATCHED, APPROVED or SENT, through one
-- function, draft_send_blockers(draft_id), enforced by a trigger on the draft
-- status, so submit_draft_batch, record_approval and log_send all obey it.
-- pipeline_readiness() tells Top G and Marvin in one call what is waiting on
-- whom, so nothing sits stuck without a visible reason.
--
-- Nothing is invented: company_profile is seeded only with the trading name
-- and the portfolio URL (both verified 12 Dec 2026). Every other value is
-- OWNER ACTION NEEDED and rendering fails visibly until Marvin enters it.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Company profile (single row, Marvin writes)
-- -----------------------------------------------------------------------------
create table if not exists public.company_profile (
  id                  boolean primary key default true check (id),
  legal_name          text,
  trading_name        text,
  entity_type         text,
  registration_number text,
  tax_id              text,
  registered_address  text,
  postal_address      text,           -- CAN-SPAM / PECR identity line
  country             text,
  governing_law       text,
  signatory_name      text,
  signatory_title     text,
  support_email       text,
  portfolio_url       text,
  brand_domain        text,
  sender_domain       text,
  sender_name         text,
  sender_mailbox      text,
  sign_off_name       text,
  opt_out_line        text,           -- appended to emails at render time when the body has none
  updated_by          text references public.agents(code),
  updated_at          timestamptz not null default now(),
  is_complete         boolean generated always as (
    legal_name is not null and registration_number is not null and postal_address is not null
    and signatory_name is not null and sign_off_name is not null and sender_mailbox is not null) stored
);
insert into public.company_profile (id, trading_name, portfolio_url, brand_domain, sender_domain)
values (true, 'Marvz Studio', 'https://marvzstudio.com/', 'marvzstudio.com', 'marvzstudio.com')
on conflict (id) do nothing;

-- -----------------------------------------------------------------------------
-- Outreach settings (single row, Marvin writes)
-- -----------------------------------------------------------------------------
create table if not exists public.outreach_settings (
  id                  boolean primary key default true check (id),
  outreach_enabled    boolean not null default false,
  sending_account_id  text,             -- a reference name only, never a password
  evidence_ttl_days   int not null default 14 check (evidence_ttl_days between 1 and 365),
  site_down_ttl_days  int not null default 7  check (site_down_ttl_days between 1 and 365),
  max_follow_ups      int not null default 1  check (max_follow_ups between 0 and 3),
  review_window_hours int not null default 48 check (review_window_hours between 1 and 720),
  updated_by          text references public.agents(code),
  updated_at          timestamptz not null default now()
);
insert into public.outreach_settings (id) values (true) on conflict (id) do nothing;

-- -----------------------------------------------------------------------------
-- Country / channel rules
-- -----------------------------------------------------------------------------
create table if not exists public.market_outreach_rules (
  market_code             text not null references public.markets(code),
  channel                 outreach_channel not null,
  allowed                 boolean not null,
  requires_entity_check   boolean not null default false,
  requires_opt_out_line   boolean not null default false,
  requires_postal_identity boolean not null default false,
  owner_decision_status   text not null default 'undecided' check (owner_decision_status in ('decided', 'undecided')),
  note                    text,
  decided_by              text references public.agents(code),
  decided_at              timestamptz,
  primary key (market_code, channel)
);
insert into public.market_outreach_rules
  (market_code, channel, allowed, requires_entity_check, requires_opt_out_line, requires_postal_identity, owner_decision_status, note) values
  ('US', 'email',        true,  false, true,  true,  'decided',   'Cold email allowed: opt-out line and postal/business identity required (CAN-SPAM).'),
  ('UK', 'email',        true,  true,  true,  true,  'decided',   'PECR: corporate subscribers (Ltd/LLP/PLC) only, with identification and opt-out. Sole traders and ordinary partnerships need consent: blocked. Not legal advice; flag for Marvin/legal review.'),
  ('AE', 'email',        false, false, true,  true,  'undecided', 'UAE cold email: awaiting Marvin''s decision (Jordan''s note, 7 Dec).'),
  ('AU', 'email',        false, false, false, false, 'decided',   'Never cold email Australia.'),
  ('CA', 'email',        false, false, true,  true,  'undecided', 'Cold email only for US, UK and Dubai.'),
  ('MX', 'email',        false, false, true,  true,  'undecided', 'Cold email only for US, UK and Dubai.'),
  ('EU', 'email',        false, false, true,  true,  'undecided', 'Cold email only for US, UK and Dubai.'),
  ('US', 'instagram',    true,  false, false, false, 'decided',   'Only where the lead''s own listing links the account.'),
  ('US', 'facebook',     true,  false, false, false, 'decided',   'Only where the lead''s own listing links the account.'),
  ('US', 'contact_form', true,  false, false, false, 'decided',   null),
  ('US', 'whatsapp',     true,  false, false, false, 'decided',   null),
  ('UK', 'instagram',    true,  false, false, false, 'decided',   'Only where the lead''s own listing links the account.'),
  ('UK', 'facebook',     true,  false, false, false, 'decided',   'Only where the lead''s own listing links the account.'),
  ('UK', 'contact_form', true,  false, false, false, 'decided',   null),
  ('UK', 'whatsapp',     true,  false, false, false, 'decided',   null),
  ('AE', 'instagram',    false, false, false, false, 'undecided', 'UAE social DMs: allowed only once Marvin decides.'),
  ('AE', 'facebook',     false, false, false, false, 'undecided', 'UAE social DMs: allowed only once Marvin decides.'),
  ('AE', 'contact_form', false, false, false, false, 'undecided', 'Awaiting Marvin''s decision.'),
  ('AE', 'whatsapp',     false, false, false, false, 'undecided', 'Awaiting Marvin''s decision.')
on conflict (market_code, channel) do nothing;

-- -----------------------------------------------------------------------------
-- Lead evidence: entity / PECR, website health, time-sensitive findings
-- -----------------------------------------------------------------------------
alter table public.leads
  add column if not exists entity_type                 text not null default 'unknown'
    check (entity_type in ('limited', 'llp', 'plc', 'sole_trader', 'partnership', 'unknown')),
  add column if not exists companies_house_number      text,
  add column if not exists companies_house_status      text,
  add column if not exists companies_house_checked_at  timestamptz,
  add column if not exists pecr_check_status           text not null default 'pending'
    check (pecr_check_status in ('pending', 'clear', 'blocked')),
  add column if not exists proof_level                 text check (proof_level in ('STRICT', 'LOOSE')),
  add column if not exists website_health              text not null default 'unknown'
    check (website_health in ('working', 'parked', 'dead', 'unregistered', 'directory_or_social', 'placeholder_host', 'no_site', 'unknown')),
  add column if not exists website_health_checked_at   timestamptz,
  add column if not exists website_health_evidence_url text,
  add column if not exists finding_type                text
    check (finding_type in ('site_down', 'not_loading', 'http_404', 'parked', 'dns_error', 'ssl_error',
                            'outdated', 'missing_menu', 'outdated_prices', 'non_mobile', 'no_site', 'other')),
  add column if not exists finding_checked_at          timestamptz;

alter table public.outreach_drafts
  add column if not exists evidence jsonb not null default '[]' check (jsonb_typeof(evidence) = 'array');

create or replace function public.finding_is_time_sensitive(p_type text) returns boolean
language sql immutable as $$
  select coalesce(p_type in ('site_down', 'not_loading', 'http_404', 'parked', 'dns_error', 'ssl_error'), false)
$$;

-- -----------------------------------------------------------------------------
-- Re-check requests (anyone asks, Hunter re-verifies through update_lead)
-- -----------------------------------------------------------------------------
create table if not exists public.recheck_requests (
  id           uuid primary key default gen_random_uuid(),
  lead_id      uuid not null references public.leads(id) on delete cascade,
  reason       text not null,
  requested_by text references public.agents(code),
  requested_at timestamptz not null default now(),
  done_at      timestamptz
);
create index if not exists recheck_requests_open_idx on public.recheck_requests (lead_id) where done_at is null;

-- a fresh verification by Hunter closes open re-check requests
create or replace function public.close_rechecks() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.last_verified_at is distinct from old.last_verified_at and new.last_verified_at > coalesce(old.last_verified_at, '-infinity') then
    update public.recheck_requests set done_at = now() where lead_id = new.id and done_at is null;
  end if;
  return new;
end $$;
drop trigger if exists trg_close_rechecks on public.leads;
create trigger trg_close_rechecks after update of last_verified_at on public.leads
  for each row execute function public.close_rechecks();

create or replace function public.request_recheck(p_lead_id uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me text; v_id uuid;
begin
  if not public.is_member() then raise exception 'Not a registered Squad CRM agent' using errcode = '42501'; end if;
  me := public.current_agent();
  if coalesce(trim(p_reason), '') = '' then raise exception 'p_reason is required'; end if;
  if not exists (select 1 from public.leads where id = p_lead_id) then raise exception 'Lead % not found', p_lead_id; end if;
  select id into v_id from public.recheck_requests where lead_id = p_lead_id and done_at is null limit 1;
  if v_id is null then
    insert into public.recheck_requests (lead_id, reason, requested_by) values (p_lead_id, p_reason, me) returning id into v_id;
  end if;
  perform public.log_activity('request_recheck', 'lead', p_lead_id, p_lead_id,
    format('Re-check requested for %s: %s', public._lead_name(p_lead_id), p_reason), jsonb_build_object('reason', p_reason));
  return jsonb_build_object('status', 'requested', 'request_id', v_id, 'assigned_to', 'hunter');
end $$;

-- Hunter (or Marvin) records compliance / evidence fields
create or replace function public.set_lead_compliance(p_lead_id uuid, p_fields jsonb, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('hunter'); v_key text;
begin
  for v_key in select jsonb_object_keys(p_fields) loop
    if v_key not in ('entity_type', 'companies_house_number', 'companies_house_status', 'companies_house_checked_at',
                     'pecr_check_status', 'proof_level', 'website_health', 'website_health_checked_at',
                     'website_health_evidence_url', 'finding_type', 'finding_checked_at') then
      raise exception 'Unknown compliance field "%"', v_key;
    end if;
  end loop;
  if p_fields->>'pecr_check_status' = 'clear'
     and coalesce(p_fields->>'entity_type', (select entity_type from public.leads where id = p_lead_id)) not in ('limited', 'llp', 'plc') then
    raise exception 'pecr_check_status clear needs entity_type limited, llp or plc (sole traders and partnerships need consent)';
  end if;
  update public.leads l set
    entity_type                 = coalesce(p_fields->>'entity_type', l.entity_type),
    companies_house_number      = coalesce(p_fields->>'companies_house_number', l.companies_house_number),
    companies_house_status      = coalesce(p_fields->>'companies_house_status', l.companies_house_status),
    companies_house_checked_at  = coalesce((p_fields->>'companies_house_checked_at')::timestamptz,
                                           case when p_fields ? 'companies_house_status' then now() end, l.companies_house_checked_at),
    pecr_check_status           = coalesce(p_fields->>'pecr_check_status', l.pecr_check_status),
    proof_level                 = coalesce(upper(p_fields->>'proof_level'), l.proof_level),
    website_health              = coalesce(p_fields->>'website_health', l.website_health),
    website_health_checked_at   = coalesce((p_fields->>'website_health_checked_at')::timestamptz,
                                           case when p_fields ? 'website_health' then now() end, l.website_health_checked_at),
    website_health_evidence_url = coalesce(p_fields->>'website_health_evidence_url', l.website_health_evidence_url),
    finding_type                = coalesce(p_fields->>'finding_type', l.finding_type),
    finding_checked_at          = coalesce((p_fields->>'finding_checked_at')::timestamptz,
                                           case when p_fields ? 'finding_type' then now() end, l.finding_checked_at),
    last_verified_at            = now()
  where l.id = p_lead_id;
  if not found then raise exception 'Lead % not found', p_lead_id; end if;
  perform public.log_activity('set_lead_compliance', 'lead', p_lead_id, p_lead_id,
    format('Evidence/compliance updated for %s (%s)', public._lead_name(p_lead_id),
           (select string_agg(k, ', ') from jsonb_object_keys(p_fields) k)) || coalesce(': ' || p_reason, ''), p_fields);
  return jsonb_build_object('status', 'updated', 'lead_id', p_lead_id);
end $$;

-- -----------------------------------------------------------------------------
-- Owner settings RPCs (Marvin only, whitelisted keys, logged)
-- -----------------------------------------------------------------------------
create or replace function public.set_company_profile(p_fields jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_key text;
begin
  if not public.is_marvin() then raise exception 'Only Marvin can change the company profile' using errcode = '42501'; end if;
  for v_key in select jsonb_object_keys(p_fields) loop
    if v_key not in ('legal_name', 'trading_name', 'entity_type', 'registration_number', 'tax_id', 'registered_address',
                     'postal_address', 'country', 'governing_law', 'signatory_name', 'signatory_title', 'support_email',
                     'portfolio_url', 'brand_domain', 'sender_domain', 'sender_name', 'sender_mailbox', 'sign_off_name',
                     'opt_out_line') then
      raise exception 'Unknown company profile field "%"', v_key;
    end if;
  end loop;
  update public.company_profile c set
    legal_name = coalesce(p_fields->>'legal_name', c.legal_name), trading_name = coalesce(p_fields->>'trading_name', c.trading_name),
    entity_type = coalesce(p_fields->>'entity_type', c.entity_type),
    registration_number = coalesce(p_fields->>'registration_number', c.registration_number),
    tax_id = coalesce(p_fields->>'tax_id', c.tax_id), registered_address = coalesce(p_fields->>'registered_address', c.registered_address),
    postal_address = coalesce(p_fields->>'postal_address', c.postal_address), country = coalesce(p_fields->>'country', c.country),
    governing_law = coalesce(p_fields->>'governing_law', c.governing_law),
    signatory_name = coalesce(p_fields->>'signatory_name', c.signatory_name),
    signatory_title = coalesce(p_fields->>'signatory_title', c.signatory_title),
    support_email = coalesce(p_fields->>'support_email', c.support_email),
    portfolio_url = coalesce(p_fields->>'portfolio_url', c.portfolio_url), brand_domain = coalesce(p_fields->>'brand_domain', c.brand_domain),
    sender_domain = coalesce(p_fields->>'sender_domain', c.sender_domain), sender_name = coalesce(p_fields->>'sender_name', c.sender_name),
    sender_mailbox = coalesce(p_fields->>'sender_mailbox', c.sender_mailbox),
    sign_off_name = coalesce(p_fields->>'sign_off_name', c.sign_off_name), opt_out_line = coalesce(p_fields->>'opt_out_line', c.opt_out_line),
    updated_by = 'marvin', updated_at = now();
  perform public.log_activity('set_company_profile', 'company_profile', null, null,
    format('Company profile updated (%s)', (select string_agg(k, ', ') from jsonb_object_keys(p_fields) k)),
    jsonb_build_object('fields', (select jsonb_agg(k) from jsonb_object_keys(p_fields) k)));
  return (select to_jsonb(c) from public.company_profile c);
end $$;

create or replace function public.set_outreach_settings(p_fields jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_key text;
begin
  if not public.is_marvin() then raise exception 'Only Marvin can change outreach settings' using errcode = '42501'; end if;
  for v_key in select jsonb_object_keys(p_fields) loop
    if v_key not in ('outreach_enabled', 'sending_account_id', 'evidence_ttl_days', 'site_down_ttl_days', 'max_follow_ups',
                     'review_window_hours') then
      raise exception 'Unknown outreach setting "%"', v_key;
    end if;
  end loop;
  update public.outreach_settings s set
    outreach_enabled = coalesce((p_fields->>'outreach_enabled')::boolean, s.outreach_enabled),
    sending_account_id = coalesce(p_fields->>'sending_account_id', s.sending_account_id),
    evidence_ttl_days = coalesce((p_fields->>'evidence_ttl_days')::int, s.evidence_ttl_days),
    site_down_ttl_days = coalesce((p_fields->>'site_down_ttl_days')::int, s.site_down_ttl_days),
    max_follow_ups = coalesce((p_fields->>'max_follow_ups')::int, s.max_follow_ups),
    review_window_hours = coalesce((p_fields->>'review_window_hours')::int, s.review_window_hours),
    updated_by = 'marvin', updated_at = now();
  perform public.log_activity('set_outreach_settings', 'outreach_settings', null, null,
    format('Outreach settings updated: %s', p_fields), p_fields);
  return (select to_jsonb(s) from public.outreach_settings s);
end $$;

create or replace function public.set_outreach_rule(p_market text, p_channel outreach_channel, p_allowed boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_marvin() then raise exception 'Only Marvin decides outreach rules' using errcode = '42501'; end if;
  if upper(p_market) = 'AU' and p_channel = 'email' and p_allowed then
    raise exception 'Australia is never cold-emailed (standing rule)';
  end if;
  insert into public.market_outreach_rules (market_code, channel, allowed, owner_decision_status, note, decided_by, decided_at)
  values (upper(p_market), p_channel, p_allowed, 'decided', p_note, 'marvin', now())
  on conflict (market_code, channel) do update set allowed = excluded.allowed, owner_decision_status = 'decided',
    note = coalesce(excluded.note, market_outreach_rules.note), decided_by = 'marvin', decided_at = now();
  perform public.log_activity('set_outreach_rule', 'market_outreach_rules', null, null,
    format('Outreach rule %s/%s → %s', upper(p_market), p_channel, case when p_allowed then 'allowed' else 'blocked' end),
    jsonb_build_object('market', upper(p_market), 'channel', p_channel, 'allowed', p_allowed, 'note', p_note));
  return jsonb_build_object('status', 'decided', 'market', upper(p_market), 'channel', p_channel, 'allowed', p_allowed);
end $$;

-- -----------------------------------------------------------------------------
-- Placeholders and rendering
-- -----------------------------------------------------------------------------
create or replace function public.draft_placeholders(p_body text, p_subject text default null) returns text[]
language sql immutable as $$
  select coalesce(array_agg(distinct m[1] order by m[1]), '{}')
    from regexp_matches(coalesce(p_subject, '') || E'\n' || coalesce(p_body, ''), '(\[[A-Z][A-Z -]*[A-Z]\])', 'g') as m
$$;

create or replace function public.has_opt_out_line(p_text text) returns boolean
language sql immutable as $$
  select coalesce(p_text, '') ~* '(unsubscribe|opt[ -]?out|reply\s+["“]?stop|rather not hear|not interested[^.]{0,60}(reply|let me know)|won.t (email|contact) you again|remove you from)'
$$;

-- The exact text, recipient and channel Marvin reviews (and the sender uses).
create or replace function public.render_draft(p_draft_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare d record; cp record; v_body text; v_subject text; v_missing text[] := '{}'; v_unknown text[]; v_tok text;
begin
  if not public.is_member() then raise exception 'Not a registered Squad CRM agent' using errcode = '42501'; end if;
  select * into d from public.outreach_drafts where id = p_draft_id;
  if d is null then raise exception 'Draft % not found', p_draft_id; end if;
  select * into cp from public.company_profile where id;
  v_body := d.body; v_subject := d.subject;
  foreach v_tok in array public.draft_placeholders(d.body, d.subject) loop
    case v_tok
      when '[SIGN-OFF NAME]' then
        if cp.sign_off_name is null then v_missing := v_missing || 'company_profile.sign_off_name'::text; end if;
      when '[PORTFOLIO LINK]' then
        if cp.portfolio_url is null then v_missing := v_missing || 'company_profile.portfolio_url'::text; end if;
      when '[SENDING ADDRESS]' then
        if cp.postal_address is null then v_missing := v_missing || 'company_profile.postal_address'::text; end if;
      else null;
    end case;
  end loop;
  v_body    := replace(replace(replace(v_body, '[SIGN-OFF NAME]', coalesce(cp.sign_off_name, '[SIGN-OFF NAME]')),
                                       '[PORTFOLIO LINK]', coalesce(cp.portfolio_url, '[PORTFOLIO LINK]')),
                       '[SENDING ADDRESS]', coalesce(cp.postal_address, '[SENDING ADDRESS]'));
  v_subject := replace(replace(replace(v_subject, '[SIGN-OFF NAME]', coalesce(cp.sign_off_name, '[SIGN-OFF NAME]')),
                                       '[PORTFOLIO LINK]', coalesce(cp.portfolio_url, '[PORTFOLIO LINK]')),
                       '[SENDING ADDRESS]', coalesce(cp.postal_address, '[SENDING ADDRESS]'));
  -- emails get the owner's opt-out line when the body has none (never a guessed one)
  if d.channel = 'email' and not public.has_opt_out_line(v_body) and cp.opt_out_line is not null then
    v_body := v_body || E'\n\n' || cp.opt_out_line;
  end if;
  v_unknown := (select coalesce(array_agg(t), '{}') from unnest(public.draft_placeholders(v_body, v_subject)) t
                 where t not in ('[SIGN-OFF NAME]', '[PORTFOLIO LINK]', '[SENDING ADDRESS]'));
  return jsonb_build_object('draft_id', d.id, 'channel', d.channel, 'recipient', d.recipient, 'language', d.language,
    'subject', v_subject, 'body', v_body, 'ok', cardinality(v_missing) = 0 and cardinality(v_unknown) = 0,
    'missing_owner_fields', to_jsonb(v_missing), 'unknown_placeholders', to_jsonb(v_unknown));
end $$;

-- -----------------------------------------------------------------------------
-- One list of reasons a draft may not be batched / approved / sent
-- p_for: 'batch' | 'approve' | 'send' ('send' adds the sending switch)
-- -----------------------------------------------------------------------------
create or replace function public.draft_send_blockers(p_draft_id uuid, p_for text default 'approve') returns text[]
language plpgsql stable security definer set search_path = public as $$
declare d record; l record; s record; cp record; r record; v jsonb; out text[] := '{}'; v_market text;
begin
  select * into d from public.outreach_drafts where id = p_draft_id;
  if d is null then return array['draft not found']; end if;
  select * into l from public.leads where id = d.lead_id;
  select * into s from public.outreach_settings where id;
  select * into cp from public.company_profile where id;
  v_market := coalesce(l.market_code, (select market_code from public.companies where id = l.company_id));

  out := out || public.outreach_blockers(d.lead_id);
  if d.on_hold then out := out || format('draft on hold: %s', coalesce(d.hold_reason, 'no reason')); end if;
  if nullif(trim(coalesce(d.recipient, '')), '') is null then out := out || 'no recipient'::text; end if;

  -- placeholders must resolve from owner-set values; unknown tokens never go out
  v := public.render_draft(p_draft_id);
  if jsonb_array_length(v->'missing_owner_fields') > 0 then
    out := out || format('placeholders need owner values: %s (OWNER ACTION NEEDED)',
                         (select string_agg(x, ', ') from jsonb_array_elements_text(v->'missing_owner_fields') x));
  end if;
  if jsonb_array_length(v->'unknown_placeholders') > 0 then
    out := out || format('unknown placeholders in the text: %s',
                         (select string_agg(x, ', ') from jsonb_array_elements_text(v->'unknown_placeholders') x));
  end if;

  -- country / channel rules
  if v_market is null then
    out := out || 'lead has no market: set it before outreach'::text;
  else
    select * into r from public.market_outreach_rules where market_code = v_market and channel = d.channel;
    if r is null or not r.allowed then
      out := out || format('%s %s outreach is not allowed%s', v_market, d.channel,
        case when r.owner_decision_status = 'undecided' then ' (awaiting Marvin''s decision)' else '' end);
    else
      if r.requires_opt_out_line and not public.has_opt_out_line(v->>'body') then
        out := out || 'email has no opt-out line (add one, or Marvin sets company_profile.opt_out_line)'::text;
      end if;
      if r.requires_postal_identity and cp.postal_address is null then
        out := out || 'postal/business identity line missing: company_profile.postal_address (OWNER ACTION NEEDED)'::text;
      end if;
      if r.requires_entity_check then
        if l.entity_type in ('sole_trader', 'partnership') then
          out := out || format('UK PECR: %s needs consent, cold email blocked', l.entity_type);
        elsif l.pecr_check_status <> 'clear' then
          out := out || format('UK PECR check is %s, not clear (Hunter confirms Ltd/LLP/PLC on Companies House)', l.pecr_check_status);
        end if;
      end if;
    end if;
  end if;

  -- freshness: evidence and time-sensitive findings
  if coalesce(l.last_verified_at, l.evidence_checked_at) is null
     or coalesce(l.last_verified_at, l.evidence_checked_at) < now() - make_interval(days => s.evidence_ttl_days) then
    out := out || format('evidence stale: last verified %s, TTL %s days (request_recheck → Hunter)',
                         coalesce(to_char(coalesce(l.last_verified_at, l.evidence_checked_at), 'YYYY-MM-DD'), 'never'),
                         s.evidence_ttl_days);
  end if;
  if public.finding_is_time_sensitive(l.finding_type)
     and (l.finding_checked_at is null or l.finding_checked_at < now() - make_interval(days => s.site_down_ttl_days)) then
    out := out || format('"%s" finding is older than %s days: Hunter re-checks before this goes out', l.finding_type, s.site_down_ttl_days);
  end if;

  if p_for = 'send' then
    if not s.outreach_enabled then out := out || 'outreach is switched off (Marvin turns it on)'::text; end if;
    if d.channel = 'email' and s.sending_account_id is null then
      out := out || 'no sending account set (OWNER ACTION NEEDED)'::text;
    end if;
  end if;
  return out;
end $$;

-- one trigger enforces it for submit_draft_batch, record_approval and log_send
create or replace function public.guard_draft_outreach() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_blockers text[];
begin
  if new.status in ('in_batch', 'approved', 'sent') and new.status is distinct from old.status then
    v_blockers := public.draft_send_blockers(new.id, case new.status when 'in_batch' then 'batch'
                                                                     when 'approved' then 'approve' else 'send' end);
    if cardinality(v_blockers) > 0 then
      raise exception 'Draft % for % cannot be %: %', new.id, coalesce(public._lead_name(new.lead_id), 'lead'),
        case new.status when 'in_batch' then 'batched' else new.status::text end, array_to_string(v_blockers, '; ')
        using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

-- -----------------------------------------------------------------------------
-- What is waiting on whom (one call for Top G's brief and Marvin's dashboard)
-- -----------------------------------------------------------------------------
create or replace function public.pipeline_readiness() returns jsonb
language sql stable security definer set search_path = public as $$
  with d as (
    select od.id, od.status, public.draft_send_blockers(od.id, 'approve') as b
      from public.outreach_drafts od where od.status in ('draft', 'ready')
  ), reasons as (
    select regexp_replace(x, ':.*$', '') as reason, count(*) as n from d, unnest(d.b) x group by 1
  )
  select jsonb_build_object(
    'drafts_pending', (select count(*) from d),
    'drafts_ready_to_batch', (select count(*) from d where cardinality(b) = 0),
    'blocked_by', coalesce((select jsonb_object_agg(reason, n) from reasons), '{}'),
    'batches_awaiting_marvin', (select count(*) from public.approval_batches where status = 'pending'),
    'batches_overdue', (select count(*) from public.approval_batches b, public.outreach_settings s
                         where b.status = 'pending' and b.submitted_at < now() - make_interval(hours => s.review_window_hours)),
    'open_rechecks', (select count(*) from public.recheck_requests where done_at is null),
    'leads_pending_manual_check', (select count(*) from public.leads where manual_check = 'PENDING'
                                     and stage not in ('lost', 'do_not_contact')),
    'company_profile_complete', (select is_complete from public.company_profile),
    'outreach_enabled', (select outreach_enabled from public.outreach_settings),
    'excluded_region_rows', (public.audit_excluded_region()->>'count')::int,
    'owner_actions', to_jsonb(array_remove(array[
      case when not (select is_complete from public.company_profile)
           then 'Enter the legal entity, postal address, signatory, sign-off name and sender mailbox in company_profile' end,
      case when (select count(*) from public.market_outreach_rules where owner_decision_status = 'undecided' and market_code = 'AE') > 0
           then 'Decide UAE outreach (email and social DMs)' end,
      case when (select factor from public.markets where code = 'AE') is null then 'Set the AED price list' end,
      case when not (select outreach_enabled from public.outreach_settings) then 'Switch outreach on when the mailbox is ready' end
    ], null)))
$$;

-- -----------------------------------------------------------------------------
-- RLS + grants
-- -----------------------------------------------------------------------------
alter table public.company_profile       enable row level security;
alter table public.outreach_settings     enable row level security;
alter table public.market_outreach_rules enable row level security;
alter table public.recheck_requests      enable row level security;
revoke all on public.company_profile, public.outreach_settings, public.market_outreach_rules, public.recheck_requests from anon;
do $$
declare t text;
begin
  foreach t in array array['company_profile', 'outreach_settings', 'market_outreach_rules', 'recheck_requests'] loop
    execute format('drop policy if exists %I on public.%I', t || '_read', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.is_member())', t || '_read', t);
    execute format('drop policy if exists %I on public.%I', t || '_owner_write', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.is_owner()) with check (public.is_owner())',
                   t || '_owner_write', t);
  end loop;
end $$;

revoke execute on function public.close_rechecks() from public, anon, authenticated;
grant execute on function
  public.finding_is_time_sensitive(text), public.request_recheck(uuid, text), public.set_lead_compliance(uuid, jsonb, text),
  public.set_company_profile(jsonb), public.set_outreach_settings(jsonb), public.set_outreach_rule(text, outreach_channel, boolean, text),
  public.draft_placeholders(text, text), public.has_opt_out_line(text), public.render_draft(uuid),
  public.draft_send_blockers(uuid, text), public.pipeline_readiness()
to authenticated, service_role;
