-- =============================================================================
-- Squad CRM — 20261212000013: markets, regions and bulk-upload safety
-- Master prompt 12 Dec 2026: §5.A1 (UAE), §4.A10 (BO quote-only), §5.A4
-- (Santa Cruz hard block), §5.A5 (dry run + idempotency), §5.A6 (no silent
-- US / Spanish defaults).
--
--  * markets get lead_allowed + pricing_enabled. AE (UAE) is added so Hunter's
--    Dubai uploads stop failing on companies_market_code_fkey. Its price
--    factor is NULL and pricing is OFF: the live pricing page has no UAE
--    market, so quoting AE is refused until Marvin sets a price list
--    (OWNER ACTION NEEDED). BO exists for Marvin's manual quotes only and can
--    never hold a lead; its BOB price list is OWNER ACTION NEEDED too.
--  * p_market is derived from the country when omitted (no more silent 'US')
--    and must agree with it when given (the Roxy's Tacos case).
--  * Santa Cruz de la Sierra / Bolivia: country BO, Santa Cruz / SCZ address
--    text, +591 / 00591 phones and market BO are refused on every path:
--    create_lead / create_leads_bulk return status excluded_region (nothing
--    stored, a log row names only the rule), and table triggers refuse any
--    insert or update (update_lead, update_company_details, imports, SQL).
--    audit_excluded_region() reports any such row already stored (expect 0).
--  * create_leads_bulk: p_dry_run (does everything, rolls it back, reports)
--    and p_idempotency_key (a repeat returns the stored result, writes nothing).
--    Rows in one batch are checked against each other (sequential insert).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Markets
-- -----------------------------------------------------------------------------
alter table public.markets alter column factor drop not null;
alter table public.markets
  add column if not exists lead_allowed    boolean not null default true,
  add column if not exists pricing_enabled boolean not null default true,
  add column if not exists note            text;

insert into public.markets (code, name, currency, symbol, factor, sort, lead_allowed, pricing_enabled, note) values
  ('AE', 'United Arab Emirates', 'AED', 'AED ', null, 7, true, false,
   'OWNER ACTION NEEDED: no UAE price list on marvzstudio.com. Quoting AE is refused until Marvin sets one.'),
  ('BO', 'Bolivia (quotes only)', 'BOB', 'Bs ', 11.650, 8, false, false,
   'Quote-only market for Marvin''s manual deals; never a lead market. OWNER ACTION NEEDED: enter the BOB price list (site: base Bs 3,500, hourly Bs 150).')
on conflict (code) do update set lead_allowed = excluded.lead_allowed, note = excluded.note;

-- country (ISO code or name) → market code; null = unknown (never guessed)
create or replace function public.market_for_country(p_country text) returns text
language sql immutable as $$
  select case upper(regexp_replace(trim(coalesce(p_country, '')), '[.\s]+', ' ', 'g'))
    when '' then null
    when 'US' then 'US' when 'USA' then 'US' when 'UNITED STATES' then 'US' when 'UNITED STATES OF AMERICA' then 'US'
    when 'CA' then 'CA' when 'CAN' then 'CA' when 'CANADA' then 'CA'
    when 'MX' then 'MX' when 'MEX' then 'MX' when 'MEXICO' then 'MX' when 'MÉXICO' then 'MX'
    when 'UK' then 'UK' when 'GB' then 'UK' when 'GBR' then 'UK' when 'UNITED KINGDOM' then 'UK' when 'GREAT BRITAIN' then 'UK'
    when 'ENGLAND' then 'UK' when 'SCOTLAND' then 'UK' when 'WALES' then 'UK' when 'NORTHERN IRELAND' then 'UK'
    when 'AE' then 'AE' when 'UAE' then 'AE' when 'ARE' then 'AE' when 'UNITED ARAB EMIRATES' then 'AE'
    when 'AU' then 'AU' when 'AUS' then 'AU' when 'AUSTRALIA' then 'AU'
    when 'BO' then 'BO' when 'BOL' then 'BO' when 'BOLIVIA' then 'BO'
    else case when upper(trim(p_country)) in ('AT','BE','HR','CY','EE','FI','FR','DE','GR','IE','IT','LV','LT','LU','MT',
                                              'NL','PT','SK','SI','ES','AUSTRIA','BELGIUM','CROATIA','CYPRUS','ESTONIA',
                                              'FINLAND','FRANCE','GERMANY','GREECE','IRELAND','ITALY','LATVIA','LITHUANIA',
                                              'LUXEMBOURG','MALTA','NETHERLANDS','PORTUGAL','SLOVAKIA','SLOVENIA','SPAIN')
              then 'EU' end
  end
$$;

-- -----------------------------------------------------------------------------
-- Santa Cruz de la Sierra / Bolivia: one rule, used everywhere
-- Returns the rule that matched, or null when the lead is in scope.
-- -----------------------------------------------------------------------------
create or replace function public.excluded_lead_reason(
  p_city text, p_country text, p_street text default null, p_region text default null,
  p_phone text default null, p_email text default null, p_website text default null,
  p_market text default null, p_whatsapp text default null
) returns text
language sql immutable as $$
  with t as (
    select lower(translate(concat_ws(' ', p_city, p_street, p_region), 'áéíóúñÁÉÍÓÚÑ', 'aeiounAEIOUN')) as addr,
           public.norm_text(p_city) as city,
           upper(regexp_replace(trim(coalesce(p_country, '')), '[.\s]+', ' ', 'g')) as country,
           lower(coalesce(public.norm_domain(p_website), '')) as web,
           lower(coalesce(split_part(p_email, '@', 2), '')) as mail
  )
  select case
    when country in ('BO', 'BOL', 'BOLIVIA')                          then 'country is Bolivia'
    when upper(trim(coalesce(p_market, ''))) = 'BO'                    then 'market BO'
    when coalesce(p_phone, '') ~ '^\s*(\+|00)\s*591'                   then 'phone +591'
    when coalesce(p_whatsapp, '') ~ '^\s*(\+|00)\s*591'                then 'WhatsApp +591'
    when addr ~ 'santa\s*cruz\s*de\s*la\s*sierra'                      then 'Santa Cruz de la Sierra address'
    when addr ~ 'santa\s*cruz' and addr ~ 'bolivia'                    then 'Santa Cruz, Bolivia address'
    when addr ~ '\mscz\M'                                              then 'SCZ address'
    when city = 'santacruz' and country = ''                           then 'Santa Cruz with no country'
    when addr ~ 'santa\s*cruz' and (web ~ '\.bo$' or mail ~ '\.bo$')   then 'Santa Cruz with a .bo domain'
  end
  from t
$$;

create or replace function public.is_excluded_region(p_city text, p_country text) returns boolean
language sql immutable as $$
  select public.excluded_lead_reason(p_city, p_country) is not null
$$;

create or replace function public.guard_excluded_company() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_why text;
begin
  v_why := public.excluded_lead_reason(new.city, new.country, new.street, new.region, null, null, new.website,
                                       new.market_code, new.whatsapp);
  if v_why is not null then
    raise exception 'Santa Cruz de la Sierra / Bolivia leads are never stored in the CRM (%). Marvin handles them manually.', v_why
      using errcode = '42501';
  end if;
  if new.market_code is not null and not coalesce((select lead_allowed from public.markets where code = new.market_code), true) then
    raise exception 'Market % is for quoting only: it cannot hold a lead', new.market_code using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_excluded_company on public.companies;
create trigger trg_guard_excluded_company before insert or update on public.companies
  for each row execute function public.guard_excluded_company();

create or replace function public.guard_excluded_contact() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.excluded_lead_reason(null, null, null, null, new.phone) is not null then
    raise exception 'Santa Cruz de la Sierra / Bolivia leads are never stored in the CRM (phone +591). Marvin handles them manually.'
      using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_excluded_contact on public.contacts;
create trigger trg_guard_excluded_contact before insert or update on public.contacts
  for each row execute function public.guard_excluded_contact();

create or replace function public.guard_lead_market() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.market_code is not null and not coalesce((select lead_allowed from public.markets where code = new.market_code), true) then
    raise exception 'Market % is for quoting only: it cannot hold a lead', new.market_code using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_lead_market on public.leads;
create trigger trg_guard_lead_market before insert or update of market_code on public.leads
  for each row execute function public.guard_lead_market();

-- read-only audit: any stored row that breaks the rule (expected: 0)
create or replace function public.audit_excluded_region() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'count', count(*),
    'leads', coalesce(jsonb_agg(jsonb_build_object('code', 'SQ-' || x.ref, 'rule', x.why) order by x.ref), '[]'),
    'message', case when count(*) = 0 then 'No Santa Cruz / Bolivia rows in the CRM.'
                    else 'STOP: these rows break the Santa Cruz rule. Report to Marvin; do not delete them yourself.' end)
  from (
    select l.ref, coalesce(
             public.excluded_lead_reason(c.city, c.country, c.street, c.region, k.phone, k.email, c.website,
                                         coalesce(l.market_code, c.market_code), c.whatsapp), 'market not allowed') as why
      from public.leads l
      join public.companies c on c.id = l.company_id
      left join public.contacts k on k.id = l.contact_id
     where public.excluded_lead_reason(c.city, c.country, c.street, c.region, k.phone, k.email, c.website,
                                       coalesce(l.market_code, c.market_code), c.whatsapp) is not null
        or coalesce(l.market_code, c.market_code) in (select code from public.markets where not lead_allowed)
  ) x
$$;

-- -----------------------------------------------------------------------------
-- Pricing refuses markets without a price list (AE, BO until Marvin sets one)
-- -----------------------------------------------------------------------------
create or replace function public.market_price(p_usd numeric, p_market text) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare m public.markets;
begin
  select * into m from public.markets where code = upper(p_market);
  if m.code is null then raise exception 'Unknown market %', p_market; end if;
  if coalesce(p_usd, 0) = 0 then return 0; end if;
  if m.code = 'US' then return p_usd; end if;
  if not m.pricing_enabled or m.factor is null then
    raise exception 'Market % has no price list yet (OWNER ACTION NEEDED: Marvin sets it). Do not quote in another currency.', m.code;
  end if;
  return round(p_usd * m.factor / 10) * 10;
end $$;

-- -----------------------------------------------------------------------------
-- Import batches: idempotency key + stored result
-- -----------------------------------------------------------------------------
alter table public.import_batches
  add column if not exists idempotency_key text unique,
  add column if not exists result          jsonb;

-- -----------------------------------------------------------------------------
-- create_lead: market from country, language by market, full region rule
-- -----------------------------------------------------------------------------
drop function if exists public.create_lead(text, text, text, text, text, text, text, text, text, text, text[], text, text,
                                           text[], text, outreach_channel, text, text, boolean, text, text, text, boolean,
                                           text, text, uuid, jsonb);
create function public.create_lead(
  p_business         text,
  p_contact_name     text default null,
  p_email            text default null,
  p_phone            text default null,
  p_website          text default null,
  p_instagram        text default null,
  p_industry         text default null,
  p_city             text default null,
  p_country          text default null,
  p_market           text default null,          -- null = derived from p_country (never a silent US)
  p_service_interest text[] default '{}',
  p_budget_band      text default 'unknown',
  p_timeline         text default null,
  p_languages        text[] default null,        -- null = by market (en for US/UK/AE/CA/AU, es for MX)
  p_source           text default null,
  p_channel          outreach_channel default null,
  p_portfolio_case   text default null,
  p_notes            text default null,
  p_force            boolean default false,
  p_street           text default null,
  p_region           text default null,
  p_postcode         text default null,
  p_hold             boolean default false,
  p_hold_reason      text default null,
  p_source_key       text default null,
  p_import_batch_id  uuid default null,
  p_details          jsonb default '{}'
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_agent('hunter');
  v_dnc jsonb; v_dupes jsonb;
  v_company uuid; v_contact uuid; v_lead uuid; v_ref bigint;
  d jsonb := coalesce(p_details, '{}');
  v_market text; v_cmarket text; v_langs text[]; v_why text;
  v_company_f jsonb; v_contact_f jsonb; v_lead_f jsonb;
begin
  if coalesce(trim(p_business), '') = '' then
    raise exception 'p_business is required';
  end if;
  v_market := upper(nullif(trim(coalesce(p_market, '')), ''));
  v_why := public.excluded_lead_reason(p_city, p_country, p_street, p_region, p_phone, p_email, p_website, v_market,
                                       d->>'whatsapp');
  if v_why is not null then
    -- out of scope: the business is never stored; the log row names only the rule, not the business
    perform public.log_activity('create_lead_refused_region', 'lead', null, null,
      format('Refused an out-of-scope lead (Santa Cruz / Bolivia rule: %s). Marvin handles these manually.', v_why),
      jsonb_build_object('rule', v_why));
    return jsonb_build_object('status', 'excluded_region', 'created', false, 'rule', v_why,
      'message', 'Santa Cruz de la Sierra / Bolivia leads are never stored in the CRM. Marvin handles them manually.');
  end if;
  v_cmarket := public.market_for_country(p_country);
  if v_market is null then
    v_market := v_cmarket;
  elsif v_cmarket is not null and v_cmarket <> v_market then
    raise exception 'p_market % does not match country % (that country is market %). Fix the market or the country.',
      v_market, p_country, v_cmarket;
  end if;
  if v_market is not null and not exists (select 1 from public.markets where code = v_market) then
    raise exception 'Unknown market % (markets: %)', v_market, (select string_agg(code, ', ' order by sort) from public.markets);
  end if;
  if v_market is not null and not (select lead_allowed from public.markets where code = v_market) then
    raise exception 'Market % is for quoting only: leads cannot be created in it', v_market;
  end if;
  v_langs := coalesce(nullif(p_languages, '{}'), case v_market when 'MX' then '{es}'
                                                   when 'US' then '{en}' when 'UK' then '{en}' when 'AE' then '{en}'
                                                   when 'CA' then '{en}' when 'AU' then '{en}' end::text[], '{}');
  if p_hold and coalesce(trim(p_hold_reason), '') = '' then
    raise exception 'p_hold_reason is required when creating a held lead';
  end if;

  -- split p_details into company / contact / lead fields (unknown keys are refused)
  v_company_f := (select coalesce(jsonb_object_agg(key, value), '{}') from jsonb_each(d)
                   where key in ('contact_form_url', 'contact_form_source_url', 'contact_form_checked_at',
                                 'instagram_source_url', 'instagram_checked_at', 'facebook_url', 'tiktok_url', 'linkedin_url',
                                 'socials_source_url', 'socials_checked_at', 'whatsapp', 'whatsapp_source_url', 'whatsapp_checked_at',
                                 'telegram', 'telegram_source_url', 'telegram_checked_at', 'review_count', 'rating',
                                 'rating_source', 'rating_source_url', 'rating_checked_at', 'site_language',
                                 'site_language_source_url', 'site_language_checked_at', 'owner_name', 'owner_role',
                                 'owner_source_url', 'owner_checked_at'));
  v_contact_f := (select coalesce(jsonb_object_agg(key, value), '{}') from jsonb_each(d)
                   where key in ('email_source_url', 'email_checked_at', 'contact_phone_source_url', 'phone_checked_at', 'contact_role'));
  v_lead_f := (select coalesce(jsonb_object_agg(key, value), '{}') from jsonb_each(d)
                where key in ('domain_status', 'domain_proof_url', 'website_problem_type', 'operating_evidence_date',
                              'evidence_checked_at', 'phone_source_url', 'last_verified_at'));
  if (select count(*) from jsonb_object_keys(d)) <>
     (select count(*) from jsonb_object_keys(v_company_f)) + (select count(*) from jsonb_object_keys(v_contact_f))
     + (select count(*) from jsonb_object_keys(v_lead_f)) then
    raise exception 'p_details has unknown keys: %',
      (select string_agg(k, ', ') from jsonb_object_keys(d) k
        where not (v_company_f ? k or v_contact_f ? k or v_lead_f ? k));
  end if;

  v_dnc := public.check_do_not_contact(p_business, p_email, p_phone, p_website, p_instagram);
  if jsonb_array_length(v_dnc) > 0 then
    perform public.log_activity('create_lead_blocked', 'lead', null, null,
      format('Blocked lead "%s": on do-not-contact list', p_business), jsonb_build_object('matches', v_dnc));
    return jsonb_build_object('status', 'do_not_contact', 'created', false, 'matches', v_dnc,
      'message', 'This business is on the do-not-contact list. Do not create or contact it.');
  end if;

  v_dupes := public.find_duplicate_leads(p_business, p_email, p_phone, p_website, p_instagram, p_street, p_city);
  if jsonb_array_length(v_dupes) > 0 and not p_force then
    return jsonb_build_object('status', 'duplicate', 'created', false, 'matches', v_dupes,
      'message', 'Possible duplicate (held leads included). Review matches; call again with p_force => true only if it is genuinely a different business.');
  end if;

  insert into public.companies (name, website, instagram, industry, city, country, market_code, notes, created_by,
                                street, region, postcode)
  values (trim(p_business), p_website, p_instagram, p_industry, p_city, p_country, v_market, p_notes, me,
          p_street, p_region, p_postcode)
  returning id into v_company;
  perform public._apply_company_details(v_company, v_company_f);

  if coalesce(p_contact_name, p_email, p_phone) is not null then
    insert into public.contacts (company_id, full_name, email, phone, languages, created_by, role)
    values (v_company, coalesce(p_contact_name, 'Unknown contact'), p_email, p_phone, v_langs, me,
            v_contact_f->>'contact_role')
    returning id into v_contact;
    perform public._apply_contact_details(v_contact,
      (v_contact_f - 'contact_role' - 'contact_phone_source_url')
      || case when v_contact_f ? 'contact_phone_source_url'
              then jsonb_build_object('phone_source_url', v_contact_f->>'contact_phone_source_url') else '{}' end
      || case when p_email is not null and not v_contact_f ? 'email_checked_at' and v_contact_f ? 'email_source_url'
              then jsonb_build_object('email_checked_at', now()) else '{}' end);
  end if;

  perform set_config('squad.reason', coalesce(case when p_hold then 'Held: ' || p_hold_reason end,
                                              'Found via ' || p_source, 'Lead created'), true);
  insert into public.leads (company_id, contact_id, stage, industry, service_interest, market_code, budget_band,
                            timeline, languages, source, channel, portfolio_case, owner_agent, created_by,
                            hold_reason, held_at, held_by, source_key, import_batch_id)
  values (v_company, v_contact, case when p_hold then 'held' else 'found' end::pipeline_stage, p_industry,
          coalesce(p_service_interest, '{}'), v_market,
          coalesce(p_budget_band, 'unknown'), p_timeline, v_langs, p_source, p_channel,
          p_portfolio_case, case when p_hold then 'hunter' else 'jordan' end, me,
          case when p_hold then p_hold_reason end, case when p_hold then now() end, case when p_hold then me end,
          p_source_key, p_import_batch_id)
  returning id, ref into v_lead, v_ref;
  perform set_config('squad.reason', '', true);
  perform public._apply_lead_evidence(v_lead, v_lead_f);

  perform public.log_activity('create_lead', 'lead', v_lead, v_lead,
    format('Created %slead SQ-%s %s (%s, %s)', case when p_hold then 'held ' else '' end, v_ref, p_business,
           coalesce(p_industry, 'industry n/a'), coalesce(v_market, 'market unknown')),
    jsonb_build_object('source', p_source, 'channel', p_channel, 'source_key', p_source_key,
                       'import_batch_id', p_import_batch_id, 'held', p_hold,
                       'forced_despite_duplicates', case when jsonb_array_length(v_dupes) > 0 then v_dupes end));

  return jsonb_build_object('status', 'created', 'created', true, 'lead_id', v_lead, 'code', 'SQ-' || v_ref,
                            'stage', case when p_hold then 'held' else 'found' end,
                            'company_id', v_company, 'contact_id', v_contact,
                            'possible_duplicates', v_dupes);
end $$;

-- -----------------------------------------------------------------------------
-- create_leads_bulk: dry run + idempotency key
-- -----------------------------------------------------------------------------
drop function if exists public.create_leads_bulk(jsonb, boolean, text, text);
create function public.create_leads_bulk(p_leads jsonb, p_force boolean default false,
                                         p_source_file text default null, p_note text default null,
                                         p_dry_run boolean default false, p_idempotency_key text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_agent('hunter');
  v_max constant int := 100;
  r jsonb; v_res jsonb; v_out jsonb := '[]'; i int := 0;
  n_created int := 0; n_dup int := 0; n_dnc int := 0; n_err int := 0; n_excl int := 0;
  v_services text[]; v_langs text[]; v_batch uuid; v_batch_ref bigint; v_prev jsonb; v_result jsonb;
  v_key text := nullif(trim(coalesce(p_idempotency_key, '')), '');
  core constant text[] := array['business', 'contact_name', 'email', 'phone', 'website', 'instagram', 'industry', 'city',
    'country', 'market', 'service_interest', 'budget_band', 'timeline', 'languages', 'source', 'channel',
    'portfolio_case', 'notes', 'force', 'street', 'region', 'postcode', 'hold', 'hold_reason', 'source_key'];
begin
  if p_leads is null or jsonb_typeof(p_leads) <> 'array' then
    raise exception 'p_leads must be a JSON array of lead objects';
  end if;
  if jsonb_array_length(p_leads) = 0 then
    raise exception 'p_leads is empty';
  end if;
  if jsonb_array_length(p_leads) > v_max then
    raise exception 'Too many leads in one call (% > %). Send them in chunks of % or fewer.',
      jsonb_array_length(p_leads), v_max, v_max;
  end if;

  -- the same idempotency key returns the earlier result and writes nothing
  if v_key is not null then
    select result into v_prev from public.import_batches where idempotency_key = v_key;
    if v_prev is not null then
      return v_prev || jsonb_build_object('replayed', true,
        'message', 'This idempotency key was already used; nothing was written again.');
    end if;
  end if;

  begin   -- a dry run does everything below, then rolls it back and reports what would happen
  insert into public.import_batches (source_file, note, created_by, idempotency_key)
  values (p_source_file, p_note, me, case when not p_dry_run then v_key end)
  returning id, ref into v_batch, v_batch_ref;

  for r in select value from jsonb_array_elements(p_leads) loop
    i := i + 1;
    begin
      if jsonb_typeof(r) <> 'object' then
        raise exception 'row is not a JSON object';
      end if;
      v_services := case jsonb_typeof(r->'service_interest')
                      when 'array' then (select coalesce(array_agg(x), '{}') from jsonb_array_elements_text(r->'service_interest') x)
                      when 'string' then string_to_array(regexp_replace(r->>'service_interest', '\s*,\s*', ',', 'g'), ',')
                      else '{}' end;
      v_langs := case jsonb_typeof(r->'languages')
                   when 'array' then (select coalesce(array_agg(x), '{}') from jsonb_array_elements_text(r->'languages') x)
                   when 'string' then string_to_array(regexp_replace(r->>'languages', '\s*,\s*', ',', 'g'), ',')
                   else null end;            -- null = by market, never a silent Spanish default

      v_res := public.create_lead(
        p_business         => r->>'business',
        p_contact_name     => nullif(trim(r->>'contact_name'), ''),
        p_email            => nullif(trim(r->>'email'), ''),
        p_phone            => nullif(trim(r->>'phone'), ''),
        p_website          => nullif(trim(r->>'website'), ''),
        p_instagram        => nullif(trim(r->>'instagram'), ''),
        p_industry         => nullif(trim(r->>'industry'), ''),
        p_city             => nullif(trim(r->>'city'), ''),
        p_country          => nullif(trim(r->>'country'), ''),
        p_market           => nullif(trim(r->>'market'), ''),
        p_service_interest => v_services,
        p_budget_band      => coalesce(nullif(trim(r->>'budget_band'), ''), 'unknown'),
        p_timeline         => nullif(trim(r->>'timeline'), ''),
        p_languages        => v_langs,
        p_source           => nullif(trim(r->>'source'), ''),
        p_channel          => nullif(lower(trim(r->>'channel')), '')::outreach_channel,
        p_portfolio_case   => nullif(trim(r->>'portfolio_case'), ''),
        p_notes            => nullif(trim(r->>'notes'), ''),
        p_force            => coalesce((r->>'force')::boolean, p_force),
        p_street           => nullif(trim(r->>'street'), ''),
        p_region           => nullif(trim(r->>'region'), ''),
        p_postcode         => nullif(trim(r->>'postcode'), ''),
        p_hold             => coalesce((r->>'hold')::boolean, false),
        p_hold_reason      => nullif(trim(r->>'hold_reason'), ''),
        p_source_key       => nullif(trim(r->>'source_key'), ''),
        p_import_batch_id  => v_batch,
        p_details          => (select coalesce(jsonb_object_agg(key, value), '{}') from jsonb_each(r)
                                where not (key = any(core)) and value <> 'null'::jsonb));

      case v_res->>'status'
        when 'created'         then n_created := n_created + 1;
        when 'duplicate'       then n_dup := n_dup + 1;
        when 'do_not_contact'  then n_dnc := n_dnc + 1;
        when 'excluded_region' then n_excl := n_excl + 1;
        else null;
      end case;
      v_out := v_out || jsonb_build_object('row', i, 'business', r->>'business', 'source_key', r->>'source_key',
        'status', v_res->>'status', 'code', v_res->>'code', 'lead_id', v_res->>'lead_id', 'stage', v_res->>'stage',
        'matches', v_res->'matches');
    exception when others then
      n_err := n_err + 1;
      v_out := v_out || jsonb_build_object('row', i, 'business', r->>'business', 'source_key', r->>'source_key',
        'status', 'error', 'error', sqlerrm);
    end;
  end loop;

  update public.import_batches set rows_total = i, rows_created = n_created, rows_skipped = i - n_created
   where id = v_batch;
  perform public.log_activity('create_leads_bulk', 'import_batch', v_batch, null,
    format('Import #%s%s: %s rows → %s created, %s duplicates, %s do-not-contact, %s out of region, %s errors',
           v_batch_ref, coalesce(' (' || p_source_file || ')', ''), i, n_created, n_dup, n_dnc, n_excl, n_err),
    jsonb_build_object('rows', i, 'created', n_created, 'duplicates', n_dup, 'do_not_contact', n_dnc,
                       'excluded_region', n_excl, 'errors', n_err, 'source_file', p_source_file));

  v_result := jsonb_build_object('status', case when p_dry_run then 'dry_run' else 'done' end,
                            'import_batch_id', case when not p_dry_run then v_batch end,
                            'import_ref', case when not p_dry_run then v_batch_ref end,
                            'total', i, 'created', n_created, 'duplicates', n_dup, 'do_not_contact', n_dnc,
                            'excluded_region', n_excl, 'errors', n_err, 'results', v_out);
  if p_dry_run then
    v_result := v_result || jsonb_build_object('message',
      'Dry run: nothing was stored. "created" means would be created; duplicates/errors are what the real run would refuse.');
    raise exception using errcode = 'P0001', message = 'squad_dry_run_rollback';
  end if;
  update public.import_batches set result = v_result where id = v_batch;
  exception when others then
    if sqlerrm = 'squad_dry_run_rollback' then return v_result; end if;
    raise;
  end;
  return v_result;
end $$;

grant execute on function
  public.market_for_country(text), public.excluded_lead_reason(text, text, text, text, text, text, text, text, text),
  public.is_excluded_region(text, text), public.audit_excluded_region(), public.market_price(numeric, text),
  public.create_lead(text, text, text, text, text, text, text, text, text, text, text[], text, text, text[], text,
                     outreach_channel, text, text, boolean, text, text, text, boolean, text, text, uuid, jsonb),
  public.create_leads_bulk(jsonb, boolean, text, text, boolean, text)
to authenticated, service_role;
revoke execute on function public.guard_excluded_company(), public.guard_excluded_contact(), public.guard_lead_market()
  from public, anon, authenticated;
