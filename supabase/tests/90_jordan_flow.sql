-- Jordan's flow (migration 20261212000016): revise, follow up once, review window, reply outcomes, lanes.
\set QUIET off
set client_min_messages = notice;

-- business days
select tests.eq(public.add_business_days('2026-12-11', 1, 'US'), '2026-12-14'::date, 'Fri + 1 business day = Mon');
select tests.eq(public.add_business_days('2026-12-14', 10, 'US'), '2026-12-28'::date, '10 business days, weekends skipped');
insert into public.market_holidays (market_code, day, name) values ('US', '2026-12-25', 'TEST ONLY');
select tests.eq(public.add_business_days('2026-12-14', 10, 'US'), '2026-12-29'::date, 'holiday table skipped');
select tests.eq(public.add_business_days('2026-12-14', 10, 'UK'), '2026-12-28'::date, 'other market unaffected');
delete from public.market_holidays where name = 'TEST ONLY';
select tests.eq(public.is_empty_follow_up('Just checking in on my last email!'), true, '"just checking in" detected');
select tests.eq(public.is_empty_follow_up('I noticed your booking page 404s on mobile; here is a fix.'), false, 'value-adding ok');

-- fixture
select tests.login('marvin');
set role authenticated;
select set_config('tests.jlead', (public.create_lead(p_business => 'Flow Fixture Tacos', p_channel => 'email',
  p_email => 'hola@flowtacos.example', p_city => 'Houston', p_country => 'US',
  p_details => '{"domain_status": "VERIFIED", "domain_proof_url": "https://flowtacos.example"}'))->>'lead_id', false);
select public.set_manual_check(current_setting('tests.jlead')::uuid, 'PASS', 'test');
reset role;

-- city lane
select tests.login('hunter');
set role authenticated;
select tests.expect_error($$select public.set_city_lane(current_setting('tests.jlead')::uuid, 'Paris')$$, 'Unknown city lane');
select tests.expect_error($$select public.set_city_lane(current_setting('tests.jlead')::uuid, 'London')$$, 'is a UK lane');
select tests.eq((public.set_city_lane(current_setting('tests.jlead')::uuid, 'Houston'))->>'day', 'Monday', 'Houston is a Monday lane');
reset role;
select tests.login('jordan');
set role authenticated;
select tests.expect_error($$select public.set_city_lane(current_setting('tests.jlead')::uuid, 'Houston')$$, 'not allowed');

-- first touch, rejected with feedback
select set_config('tests.j1', (public.create_draft(current_setting('tests.jlead')::uuid,
  'Hi, your menu page is a PDF that fails on phones. Not interested? Reply "stop".',
  p_recipient => 'hola@flowtacos.example'))->>'draft_id', false);
select tests.expect_error($$select public.revise_draft(current_setting('tests.j1')::uuid, 'x', 'y')$$, 'Only a rejected draft');
select set_config('tests.jb1', (public.submit_draft_batch(array[current_setting('tests.j1')::uuid], 'flow'))->>'batch_id', false);
reset role;
select tests.eq((select review_due_at = submitted_at + interval '48 hours' from public.approval_batches
                  where id = current_setting('tests.jb1')::uuid), true, 'review due 48h after submission');
select tests.login('marvin');
set role authenticated;
select public.record_approval(current_setting('tests.jb1')::uuid, p_rejected_ids => array[current_setting('tests.j1')::uuid],
                              p_feedback => jsonb_build_object(current_setting('tests.j1'), 'Lead with the menu fix, shorter.'));
reset role;

-- revise: v2 carries Marvin's feedback; v1 stays readable
select tests.login('jordan');
set role authenticated;
select tests.expect_error($$select public.revise_draft(current_setting('tests.j1')::uuid, 'New body', '')$$, 'p_note is required');
do $$
declare r jsonb;
begin
  r := public.revise_draft(current_setting('tests.j1')::uuid,
         'Your menu PDF fails on phones; I can fix it this week. Not interested? Reply "stop".', 'Shorter, menu fix first');
  perform tests.eq(r->>'version', '2', 'revision is v2');
  perform tests.eq(r->>'marvin_feedback', 'Lead with the menu fix, shorter.', 'feedback carried forward');
  perform set_config('tests.j2', r->>'draft_id', false);
end $$;
select tests.expect_error($$select public.revise_draft(current_setting('tests.j1')::uuid, 'Again', 'again')$$, 'already has a revision');
select tests.eq((select status::text from public.outreach_drafts where id = current_setting('tests.j1')::uuid), 'rejected',
                'v1 stays readable as rejected');
select tests.eq(array_to_string(public.draft_review_warnings(current_setting('tests.j2')::uuid), ';') like '%revision v2%', true,
                'review shows the revision');
select set_config('tests.jb2', (public.submit_draft_batch(array[current_setting('tests.j2')::uuid], 'flow v2'))->>'batch_id', false);
reset role;

-- one reminder, never approval
select tests.login('top_g');
set role authenticated;
select tests.expect_error($$select public.mark_batch_reminded(current_setting('tests.jb2')::uuid)$$, 'not overdue');
reset role;
update public.approval_batches set review_due_at = now() - interval '1 hour' where id = current_setting('tests.jb2')::uuid;
select tests.login('top_g');
set role authenticated;
select tests.eq((public.mark_batch_reminded(current_setting('tests.jb2')::uuid))->>'status', 'reminded', 'reminder recorded');
select tests.eq((public.mark_batch_reminded(current_setting('tests.jb2')::uuid))->>'status', 'already_reminded', 'only one reminder');
select tests.eq(jsonb_array_length((public.pipeline_flow())->'batches_overdue') >= 1, true, 'overdue batch listed');
reset role;
select tests.eq((select status::text from public.approval_batches where id = current_setting('tests.jb2')::uuid), 'pending',
                'reminder never changes status');
select tests.login('jordan');
set role authenticated;
select tests.expect_error($$select public.mark_batch_reminded(current_setting('tests.jb2')::uuid)$$, 'not allowed');
reset role;

select tests.login('marvin');
set role authenticated;
select public.record_approval(current_setting('tests.jb2')::uuid);
reset role;

-- send (local test DB only) → follow-up due in 10 business days
select tests.login('jordan');
set role authenticated;
select tests.eq((public.log_send(current_setting('tests.j2')::uuid, null, '2026-12-14 10:00+00'))->>'follow_up_due_on', '2026-12-28',
                'follow-up due 10 business days after the send');
select tests.expect_error($$select public.create_draft(current_setting('tests.jlead')::uuid, 'Another first touch',
                            p_recipient => 'hola@flowtacos.example')$$, 'already contacted');
select tests.expect_error($$select public.create_follow_up(current_setting('tests.j2')::uuid, 'Just checking in!')$$, 'must add value');
select set_config('tests.jf', (public.create_follow_up(current_setting('tests.j2')::uuid,
  'Quick mock-up of the mobile menu: it loads in 1s. Not interested? Reply "stop".'))->>'draft_id', false);
select tests.expect_error($$select public.create_follow_up(current_setting('tests.j2')::uuid, 'A second idea for you.')$$,
                          'limit reached');
reset role;
update public.outreach_drafts set follow_up_due_on = current_date + 3 where id = current_setting('tests.jf')::uuid;
select tests.login('jordan');
set role authenticated;
select tests.expect_error($$select public.submit_draft_batch(array[current_setting('tests.jf')::uuid])$$, 'not due until');
reset role;
update public.outreach_drafts set follow_up_due_on = current_date - 1 where id in (current_setting('tests.jf')::uuid, current_setting('tests.j2')::uuid);
select tests.eq((select count(*) from public.follow_ups_due(0) where lead_id = current_setting('tests.jlead')::uuid), 1::bigint,
                'follow_ups_due lists the lead');
select tests.login('jordan');
set role authenticated;
select tests.eq((public.submit_draft_batch(array[current_setting('tests.jf')::uuid], 'follow-up'))->>'status', 'pending',
                'due follow-up can be batched for Marvin');

-- a "no" reply cancels the pending follow-up and blocks the contact; Quinn not handed a "no"
select tests.expect_error($$select public.log_reply(current_setting('tests.jlead')::uuid, 'x', p_outcome => 'maybe')$$,
                          'p_outcome must be');
select tests.eq((public.log_reply(current_setting('tests.jlead')::uuid, 'Not for us, thanks', 'email', p_outcome => 'no'))->>'stage',
                'do_not_contact', '"no" puts the lead on do-not-contact');
reset role;
select tests.eq((select status::text from public.outreach_drafts where id = current_setting('tests.jf')::uuid), 'rejected',
                'pending follow-up cancelled');
select tests.eq((select count(*) from public.do_not_contact where value = 'hola@flowtacos.example'), 1::bigint, 'contact blocked');

-- an interested reply notifies Marvin and still hands to Quinn (default ON)
select tests.login('marvin');
set role authenticated;
select set_config('tests.jlead2', (public.create_lead(p_business => 'Flow Fixture Pizza', p_channel => 'instagram',
  p_instagram => '@flowpizza_example', p_city => 'Miami', p_country => 'US',
  p_details => '{"domain_status": "NSC"}'))->>'lead_id', false);
reset role;
update public.leads set stage = 'sent' where id = current_setting('tests.jlead2')::uuid;  -- fixture shortcut
select tests.login('quinn');
set role authenticated;
select tests.eq((public.log_reply(current_setting('tests.jlead2')::uuid, 'Sounds great, call me', p_outcome => 'interested'))->>'owner',
                'quinn', 'interested reply goes to Quinn (default ON)');
reset role;
select tests.eq((select count(*) from public.owner_notifications where lead_id = current_setting('tests.jlead2')::uuid
                   and kind = 'interested_reply'), 1::bigint, 'Marvin notified');

-- UAE email drafts are created on hold; free-mail flagged
select tests.login('hunter');
set role authenticated;
select set_config('tests.jae', (public.create_lead(p_business => 'Flow Fixture Shawarma', p_channel => 'email',
  p_email => 'flowshawarma@gmail.com', p_city => 'Dubai', p_country => 'AE',
  p_details => '{"domain_status": "NSC"}'))->>'lead_id', false);
reset role;
select tests.eq((select k.email_is_freemail from public.leads l join public.contacts k on k.id = l.contact_id
                  where l.id = current_setting('tests.jae')::uuid), true, 'gmail flagged as free-mail');
select tests.login('jordan');
set role authenticated;
select set_config('tests.jaed', (public.create_draft(current_setting('tests.jae')::uuid, 'Hello, one idea for you.',
  p_recipient => 'flowshawarma@gmail.com'))->>'draft_id', false);
reset role;
select tests.eq((select on_hold::text || '/' || hold_reason from public.outreach_drafts where id = current_setting('tests.jaed')::uuid),
                'true/UAE cold email undecided', 'AE email draft held');
select tests.eq(array_to_string(public.draft_review_warnings(current_setting('tests.jaed')::uuid), ';') like '%free-mail%', true,
                'free-mail warning shown');

\echo ✓ jordan flow tests passed
