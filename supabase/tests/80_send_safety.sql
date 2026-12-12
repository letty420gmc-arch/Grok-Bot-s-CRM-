-- Send-safety gates (migration 20261212000015) and the sole-approver matrix (§9.2).
-- Drafting stays open; batching, approving and sending go through draft_send_blockers().
\set QUIET off
set client_min_messages = notice;

-- ---------------------------------------------------------------------------
-- Pure helpers
-- ---------------------------------------------------------------------------
select tests.eq(public.draft_placeholders('Hi [OWNER NAME], see [PORTFOLIO LINK]. — [SIGN-OFF NAME]'),
                '{"[OWNER NAME]","[PORTFOLIO LINK]","[SIGN-OFF NAME]"}'::text[], 'placeholders are found');
select tests.eq(public.has_opt_out_line('Not interested? Reply "stop" and we won''t contact you again.'), true, 'opt-out recognised');
select tests.eq(public.has_opt_out_line('Hope to hear from you soon.'), false, 'no opt-out recognised');
select tests.eq(public.finding_is_time_sensitive('site_down'), true, 'site_down is time-sensitive');
select tests.eq(public.finding_is_time_sensitive('outdated'), false, 'outdated is not time-sensitive');

-- ---------------------------------------------------------------------------
-- Owner settings: Marvin only, for every other agent
-- ---------------------------------------------------------------------------
do $$
declare a text;
begin
  foreach a in array array['letty', 'top_g', 'hunter', 'jordan'] loop
    perform tests.login(a);
    set local role authenticated;
    perform tests.expect_error($q$select public.set_company_profile('{"sign_off_name": "x"}')$q$, 'Only Marvin');
    perform tests.expect_error($q$select public.set_outreach_settings('{"outreach_enabled": true}')$q$, 'Only Marvin');
    perform tests.expect_error($q$select public.set_outreach_rule('AE', 'email', true)$q$, 'Only Marvin');
    reset role;
  end loop;
end $$;

select tests.login('marvin');
set role authenticated;
select tests.expect_error($$select public.set_outreach_rule('AU', 'email', true)$$, 'never cold-emailed');
select tests.expect_error($$select public.set_company_profile('{"password": "x"}')$$, 'Unknown company profile field');
select tests.expect_error($$select public.set_outreach_settings('{"smtp_password": "x"}')$$, 'Unknown outreach setting');

-- fixture: a US lead Marvin has checked, with a pending draft from Jordan
select set_config('tests.slead', (public.create_lead(p_business => 'Send Safety Deli', p_channel => 'email',
  p_email => 'hello@sendsafety.example', p_city => 'Austin', p_country => 'US',
  p_details => '{"domain_status": "VERIFIED", "domain_proof_url": "https://sendsafety.example"}'))->>'lead_id', false);
select public.set_manual_check(current_setting('tests.slead')::uuid, 'PASS', 'test');
reset role;

select tests.login('jordan');
set role authenticated;
select set_config('tests.sdraft', (public.create_draft(current_setting('tests.slead')::uuid,
  'Hi, one idea for your site: [PORTFOLIO LINK]. — [SIGN-OFF NAME]', p_recipient => 'hello@sendsafety.example'))->>'draft_id', false);
select set_config('tests.sbad', (public.create_draft(current_setting('tests.slead')::uuid,
  'Hi [OWNER NAME], quick idea.', p_recipient => 'hello@sendsafety.example'))->>'draft_id', false);

-- placeholders resolve from company_profile; the owner opt-out line is appended
select tests.eq((public.render_draft(current_setting('tests.sdraft')::uuid))->>'ok', 'true', 'render ok with owner values');
select tests.eq((public.render_draft(current_setting('tests.sdraft')::uuid))->>'body' like '%Demo Studio%', true, 'sign-off filled');
select tests.eq(public.has_opt_out_line((public.render_draft(current_setting('tests.sdraft')::uuid))->>'body'), true,
                'opt-out line appended at render');
select tests.eq(cardinality(public.draft_send_blockers(current_setting('tests.sdraft')::uuid, 'send')), 0,
                'clean US draft has no blockers');
select tests.eq(array_to_string(public.draft_send_blockers(current_setting('tests.sbad')::uuid, 'batch'), ';')
                like '%unknown placeholders%[OWNER NAME]%', true, 'unknown placeholder blocks batching');
select tests.expect_error($$select public.submit_draft_batch(array[current_setting('tests.sbad')::uuid])$$, 'unknown placeholders');
reset role;

-- missing owner value blocks (simulate an empty sign-off)
update public.company_profile set sign_off_name = null where id;
select tests.eq(array_to_string(public.draft_send_blockers(current_setting('tests.sdraft')::uuid), ';')
                like '%company_profile.sign_off_name%OWNER ACTION NEEDED%', true, 'missing owner value blocks');
update public.company_profile set sign_off_name = 'Demo Studio' where id;

-- ---------------------------------------------------------------------------
-- Freshness: stale evidence and old site-down findings
-- ---------------------------------------------------------------------------
update public.leads set last_verified_at = now() - interval '30 days', evidence_checked_at = now() - interval '30 days'
 where id = current_setting('tests.slead')::uuid;
select tests.eq(array_to_string(public.draft_send_blockers(current_setting('tests.sdraft')::uuid), ';') like '%evidence stale%',
                true, 'stale evidence blocks');
select tests.login('top_g');
set role authenticated;
select tests.expect_error($$select public.request_recheck(current_setting('tests.slead')::uuid, '')$$, 'p_reason is required');
select public.request_recheck(current_setting('tests.slead')::uuid, 'Evidence older than 14 days');
reset role;
select tests.eq((select count(*) from public.recheck_requests where lead_id = current_setting('tests.slead')::uuid and done_at is null),
                1::bigint, 'recheck request open');
select tests.login('hunter');
set role authenticated;
select public.set_lead_compliance(current_setting('tests.slead')::uuid,
  jsonb_build_object('finding_type', 'site_down', 'finding_checked_at', (now() - interval '10 days')::text), 'Re-checked');
reset role;
select tests.eq((select count(*) from public.recheck_requests where lead_id = current_setting('tests.slead')::uuid and done_at is null),
                0::bigint, 'Hunter re-check closes the request');
select tests.eq(array_to_string(public.draft_send_blockers(current_setting('tests.sdraft')::uuid), ';') like '%evidence stale%',
                false, 'fresh evidence after re-check');
select tests.eq(array_to_string(public.draft_send_blockers(current_setting('tests.sdraft')::uuid), ';') like '%site_down%',
                true, 'old site-down finding blocks');
select tests.login('hunter');
set role authenticated;
select public.set_lead_compliance(current_setting('tests.slead')::uuid,
  jsonb_build_object('finding_checked_at', now()::text), 'Still down today');
reset role;
select tests.eq(cardinality(public.draft_send_blockers(current_setting('tests.sdraft')::uuid, 'send')), 0,
                'fresh site-down finding passes');

-- ---------------------------------------------------------------------------
-- Sending switch: only 'send' checks it
-- ---------------------------------------------------------------------------
update public.outreach_settings set outreach_enabled = false where id;
select tests.eq(array_to_string(public.draft_send_blockers(current_setting('tests.sdraft')::uuid, 'send'), ';') like '%switched off%',
                true, 'switch off blocks sending');
select tests.eq(cardinality(public.draft_send_blockers(current_setting('tests.sdraft')::uuid, 'approve')), 0,
                'switch off does not block review');
update public.outreach_settings set outreach_enabled = true where id;

-- ---------------------------------------------------------------------------
-- Country rules: UK PECR, AE undecided, AU email never
-- ---------------------------------------------------------------------------
select tests.login('hunter');
set role authenticated;
select tests.expect_error($$select public.set_lead_compliance(current_setting('tests.slead')::uuid,
  '{"entity_type": "sole_trader", "pecr_check_status": "clear"}')$$, 'needs entity_type limited');
select tests.expect_error($$select public.set_lead_compliance(current_setting('tests.slead')::uuid, '{"api_key": "x"}')$$,
                          'Unknown compliance field');
reset role;
select tests.eq((select allowed from public.market_outreach_rules where market_code = 'AU' and channel = 'email'), false,
                'AU email blocked');
select tests.eq((select owner_decision_status from public.market_outreach_rules where market_code = 'AE' and channel = 'email'),
                'undecided', 'AE email awaits Marvin');

-- ---------------------------------------------------------------------------
-- Sole approver (§9.2): nobody but Marvin approves, passes or decides
-- ---------------------------------------------------------------------------
select tests.login('jordan');
set role authenticated;
select set_config('tests.sbatch', (public.submit_draft_batch(array[current_setting('tests.sdraft')::uuid], 'send safety'))->>'batch_id', false);
reset role;
do $$
declare a text;
begin
  foreach a in array array['letty', 'top_g', 'hunter', 'jordan'] loop
    perform tests.login(a);
    set local role authenticated;
    perform tests.expect_error($q$select public.record_approval(current_setting('tests.sbatch')::uuid)$q$, '');
    perform tests.expect_error($q$select public.set_manual_check(current_setting('tests.slead')::uuid, 'FAIL', 'x')$q$, 'Only Marvin');
    perform tests.expect_error($q$select public.set_manual_check_bulk(array[current_setting('tests.slead')::uuid], 'PASS', 'x')$q$, '');
    reset role;
  end loop;
end $$;
select tests.eq((select status::text from public.approval_batches where id = current_setting('tests.sbatch')::uuid), 'pending',
                'batch still pending after non-owner attempts');

-- readiness report for Top G and Marvin
select tests.login('top_g');
set role authenticated;
select tests.eq((public.pipeline_readiness()) ? 'blocked_by' and (public.pipeline_readiness()) ? 'owner_actions'
                and (public.pipeline_readiness()) ? 'batches_awaiting_marvin', true, 'pipeline_readiness keys');
select tests.eq(((public.pipeline_readiness())->>'batches_awaiting_marvin')::int >= 1, true, 'pending batch counted');
reset role;

\echo ✓ send safety tests passed
