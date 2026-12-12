-- Pipeline unblock (migrations 20261212000011–13): drafting with PENDING,
-- new channels, markets (AE/BO), Santa Cruz hard block, bulk dry run.
\set QUIET off
set client_min_messages = notice;

-- fixtures ------------------------------------------------------------------
select tests.login('hunter');
set role authenticated;
do $$
declare r jsonb;
begin
  r := public.create_lead(p_business => 'Unblock Taqueria Houston', p_email => 'hola@unblocktaq.example', p_channel => 'email',
         p_city => 'Houston', p_country => 'US', p_details => '{"domain_status": "NSC", "website_problem_type": "no_site"}');
  perform set_config('tests.u1', r->>'lead_id', false);
  perform tests.eq((select market_code from public.leads where id = (r->>'lead_id')::uuid), 'US', 'market derived from country US');
  perform tests.eq((select array_to_string(languages, ',') from public.leads where id = (r->>'lead_id')::uuid), 'en',
                   'language defaults to en for a US lead (no silent es)');

  r := public.create_lead(p_business => 'Unblock Shawarma Deira', p_phone => '+971 4 555 0101', p_city => 'Dubai', p_country => 'AE',
         p_details => '{"domain_status": "NSC", "website_problem_type": "no_site", "facebook_url": "https://facebook.com/unblockshawarma"}');
  perform tests.eq(r->>'status', 'created', 'AE: Dubai lead can be uploaded (UAE market exists)');
  perform set_config('tests.u2', r->>'lead_id', false);
  perform tests.eq((select market_code from public.leads where id = (r->>'lead_id')::uuid), 'AE', 'AE: market derived from country');

  r := public.create_lead(p_business => 'Unblock Unverified Diner', p_email => 'x@unverified.example', p_city => 'Miami', p_country => 'US');
  perform set_config('tests.u3', r->>'lead_id', false);
  r := public.create_lead(p_business => 'Unblock Fail Bistro', p_email => 'x@failbistro.example', p_city => 'Miami', p_country => 'US',
         p_details => '{"domain_status": "NSC"}');
  perform set_config('tests.u4', r->>'lead_id', false);
end $$;
select tests.expect_error($$select public.create_lead(p_business => 'Roxys Tacos Mismatch', p_city => 'Houston', p_country => 'US', p_market => 'UK')$$,
                          'does not match country');
select tests.expect_error($$select public.create_lead(p_business => 'Nowhere Market Co', p_market => 'ZZ')$$, 'Unknown market');
reset role;

-- #11 PENDING can be drafted; PASS still gates batch / approval / send ---------
select tests.login('jordan');
set role authenticated;
do $$
declare r jsonb;
begin
  r := public.create_draft(current_setting('tests.u1')::uuid, 'Hi Unblock team, your Google listing has no website.',
                           'email', 'An idea', p_recipient => 'hola@unblocktaq.example');
  perform tests.eq(r->>'status', 'ready', '#11 draft stored while manual_check is PENDING');
  perform tests.eq(r->>'language', 'en', '#11 draft language follows the lead (en), not es');
  perform tests.eq(r->>'awaiting' like '%PASS%', true, '#11 response says it waits for Marvin''s PASS');
  perform tests.eq((select stage::text from public.leads where id = current_setting('tests.u1')::uuid), 'draft_ready',
                   '#11 only stage effect: found → draft_ready');
  perform tests.eq((select manual_check from public.leads where id = current_setting('tests.u1')::uuid), 'PENDING',
                   '#11 manual_check untouched');
  perform set_config('tests.ud1', r->>'draft_id', false);
end $$;
select tests.expect_error($$select public.submit_draft_batch(array[current_setting('tests.ud1')::uuid])$$, 'PENDING');
select tests.expect_error($$select public.create_draft(current_setting('tests.u3')::uuid, 'Hi', 'email', p_recipient => 'x@unverified.example')$$,
                          'UNVERIFIED');
-- channel / recipient rules
select tests.expect_error($$select public.create_draft(current_setting('tests.u2')::uuid, 'Hi', 'email', p_recipient => '+971 4 555 0101')$$,
                          'needs an email address');
select tests.expect_error($$select public.create_draft(current_setting('tests.u2')::uuid, 'Hi', 'contact_form', p_recipient => '+971 4 555 0101')$$,
                          'form''s http(s) URL');
do $$
declare r jsonb;
begin
  r := public.create_draft(current_setting('tests.u2')::uuid, 'Hi team, your Facebook page lists no menu.', 'facebook',
                           p_recipient => 'https://facebook.com/unblockshawarma');
  perform tests.eq((select channel::text from public.outreach_drafts where id = (r->>'draft_id')::uuid), 'facebook',
                   '#12 facebook channel stored as facebook');
end $$;
reset role;

-- FAIL blocks drafting; bulk manual check is Marvin only ----------------------
select tests.login('top_g');
set role authenticated;
select tests.expect_error($$select public.set_manual_check_bulk(array[current_setting('tests.u4')::uuid], 'FAIL')$$, 'Only Marvin');
reset role;
select tests.login('letty');
set role authenticated;
select tests.expect_error($$select public.set_manual_check_bulk(array[current_setting('tests.u4')::uuid], 'PASS')$$, 'Only Marvin');
reset role;
select tests.login('marvin');
set role authenticated;
do $$
declare r jsonb;
begin
  r := public.set_manual_check_bulk(array[current_setting('tests.u4')::uuid, gen_random_uuid()], 'FAIL', 'Closed down');
  perform tests.eq((r->>'set')::int, 1, 'bulk manual check: valid id set');
  perform tests.eq(r->'results'->1->>'status', 'error', 'bulk manual check: bad id reported, not fatal');
end $$;
reset role;
select tests.login('jordan');
set role authenticated;
select tests.expect_error($$select public.create_draft(current_setting('tests.u4')::uuid, 'Hi', 'email', p_recipient => 'x@failbistro.example')$$,
                          'manual check is FAIL');
reset role;

-- PASS → batch; withdrawing PASS before the decision blocks approval ----------
select tests.login('marvin');
set role authenticated;
select public.set_manual_check(current_setting('tests.u1')::uuid, 'PASS', 'checked');
reset role;
select tests.login('jordan');
set role authenticated;
select set_config('tests.ub1', (public.submit_draft_batch(array[current_setting('tests.ud1')::uuid]))->>'batch_id', false);
reset role;
select tests.login('marvin');
set role authenticated;
select public.set_manual_check(current_setting('tests.u1')::uuid, 'PENDING', 'Re-checking the listing');
select tests.expect_error($$select public.record_approval(current_setting('tests.ub1')::uuid)$$, 'PENDING');
reset role;

-- markets: AE has no price list, BO is quote-only ------------------------------
select tests.login('quinn');
set role authenticated;
select tests.expect_error($$select public.quote_deal('presence', '[]', 'AE')$$, 'no price list');
select tests.expect_error($$select public.quote_deal('presence', '[]', 'BO')$$, 'no price list');
select tests.eq((public.quote_deal('presence', '[]', 'UK'))->>'currency' is not null
                or (public.quote_deal('presence', '[]', 'UK')) is not null, true, 'UK quote still works');
reset role;

-- Santa Cruz / Bolivia hard block ---------------------------------------------
select tests.login('hunter');
set role authenticated;
do $$
declare r jsonb; v text;
begin
  for v in select unnest(array[
      '{"p_business": "SC1", "p_city": "Santa Cruz de la Sierra"}',
      '{"p_business": "SC2", "p_city": "Santa Cruz", "p_country": "Bolivia"}',
      '{"p_business": "SC3", "p_city": "La Paz", "p_country": "BO"}',
      '{"p_business": "SC4", "p_phone": "+591 70000002"}',
      '{"p_business": "SC5", "p_phone": "00591 70000003"}',
      '{"p_business": "SC6", "p_street": "Av. San Martin, Equipetrol, SCZ"}',
      '{"p_business": "SC7", "p_street": "Calle Libertad, Santa Cruz, Bolivia"}',
      '{"p_business": "SC8", "p_city": "Santa Cruz", "p_country": "", "p_website": "sc8.com.bo"}',
      '{"p_business": "SC9", "p_market": "BO"}'
    ]) loop
    r := public.create_lead(p_business => v::jsonb->>'p_business', p_city => v::jsonb->>'p_city',
           p_country => v::jsonb->>'p_country', p_phone => v::jsonb->>'p_phone', p_street => v::jsonb->>'p_street',
           p_website => v::jsonb->>'p_website', p_market => v::jsonb->>'p_market');
    perform tests.eq(r->>'status', 'excluded_region', 'Santa Cruz rule refuses ' || (v::jsonb->>'p_business') || ' (' || coalesce(r->>'rule', '?') || ')');
  end loop;
  perform tests.eq((select count(*) from public.companies where name ~ '^SC[0-9]$'), 0::bigint, 'Santa Cruz: nothing stored');
  perform tests.eq((select count(*) from public.activity_log where action = 'create_lead_refused_region'
                      and summary !~ 'SC[0-9]'), (select count(*) from public.activity_log where action = 'create_lead_refused_region'),
                   'Santa Cruz: refusal logged without naming the business');
  r := public.create_lead(p_business => 'Santa Cruz Beach Cafe', p_city => 'Santa Cruz', p_country => 'US');
  perform tests.eq(r->>'status', 'created', 'Santa Cruz, California still allowed');
end $$;
-- later edits cannot move a lead into the excluded region
select tests.expect_error($$select public.update_company_details(
  (select company_id from public.leads where id = current_setting('tests.u1')::uuid), '{"city": "Santa Cruz de la Sierra"}')$$,
  'Santa Cruz de la Sierra');
select tests.expect_error($$select public.update_contact_details(
  (select contact_id from public.leads where id = current_setting('tests.u1')::uuid), '{"phone": "+591 71111111"}')$$,
  'Bolivia');
select tests.expect_error($$select public.update_lead(current_setting('tests.u1')::uuid, '{"market_code": "BO"}')$$, 'quoting only');
reset role;
select tests.eq((public.audit_excluded_region())->>'count', '0', 'audit_excluded_region() = 0');

-- bulk: dry run stores nothing; idempotency key replays ------------------------
select tests.login('hunter');
set role authenticated;
do $$
declare r jsonb; n_before bigint := (select count(*) from public.leads); b_before bigint := (select count(*) from public.import_batches);
begin
  r := public.create_leads_bulk($j$[
    {"business": "Dry Run Grill", "city": "Dubai", "country": "AE", "phone": "+971 4 555 0199", "source_key": "B1207-DXB-001"},
    {"business": "Dry Run Grill", "city": "Dubai", "country": "AE"},
    {"business": "Dry Run Scz", "city": "Santa Cruz de la Sierra"}
  ]$j$, p_dry_run => true);
  perform tests.eq(r->>'status', 'dry_run', 'dry run: status');
  perform tests.eq((r->>'created')::int, 1, 'dry run: would create 1');
  perform tests.eq((r->>'duplicates')::int, 1, 'dry run: in-batch duplicate detected');
  perform tests.eq((r->>'excluded_region')::int, 1, 'dry run: Santa Cruz refused');
  perform tests.eq((select count(*) from public.leads), n_before, 'dry run: no lead stored');
  perform tests.eq((select count(*) from public.import_batches), b_before, 'dry run: no import batch stored');

  r := public.create_leads_bulk('[{"business": "Idem Cafe Dubai", "city": "Dubai", "country": "AE"}]',
                                p_idempotency_key => 'dubai-2026-12-12-chunk-1');
  perform tests.eq((r->>'created')::int, 1, 'idempotent: first run creates');
  r := public.create_leads_bulk('[{"business": "Idem Cafe Dubai", "city": "Dubai", "country": "AE"}]',
                                p_idempotency_key => 'dubai-2026-12-12-chunk-1');
  perform tests.eq((r->>'replayed')::boolean, true, 'idempotent: repeat key replays');
  perform tests.eq((select count(*) from public.companies where name = 'Idem Cafe Dubai'), 1::bigint, 'idempotent: still one lead');
end $$;
reset role;

\echo ✓ pipeline unblock tests passed
