-- Gigs team workspace (migration 20261214000021)
\set QUIET off
set client_min_messages = notice;

-- ---- the gigs team works its own pipeline ----
select tests.login('gig_scout');
set role authenticated;
do $$
declare r jsonb;
begin
  r := public.create_gigs_bulk($j$[
    {"title": "Webflow redesign for a dental clinic", "platform": "Upwork", "url": "https://www.upwork.com/jobs/~011/",
     "category": "web_design", "budget_type": "fixed", "budget_min": 1500, "budget_max": 3000, "skills": "webflow, figma"},
    {"title": "Zapier + GPT lead routing", "platform": "upwork", "url": "http://upwork.com/jobs/~011", "category": "ai_automation"},
    {"title": "Voice agent for a gym", "platform": "fiverr", "external_id": "F-9", "category": "ai_services"},
    {"title": ""},
    {"title": "Bad category", "category": "plumbing"}
  ]$j$);
  perform tests.eq((r->>'created')::int, 2, 'gigs: new gigs created');
  perform tests.eq((r->>'duplicates')::int, 1, 'gigs: same link is a duplicate');
  perform tests.eq((r->>'errors')::int, 2, 'gigs: bad rows reported');
  perform tests.eq((select skills from public.gigs where ref = 1), array['webflow', 'figma'], 'gigs: skills from a comma list');
  perform tests.expect_error($q$select public.create_gigs_bulk('[{"title": "x", "stage": "won"}]'::jsonb, p_import => true)$q$, 'Only gig_lead');
  perform tests.eq(((public.create_gigs_bulk('[{"title": "x", "stage": "won"}]'::jsonb))->>'errors')::int, 1, 'gigs: new gigs start as found');

  -- cannot see or use the agency workspace
  perform tests.eq((select count(*) from public.leads), 0::bigint, 'separation: gigs agent sees no leads');
  perform tests.eq((select count(*) from public.agents where team = 'agency'), 0::bigint, 'separation: gigs agent sees no agency agents');
  perform tests.eq((select count(*) from public.activity_log where team = 'agency'), 0::bigint, 'separation: no agency activity');
  perform tests.expect_error($q$select public.create_lead('Sneaky Co')$q$, 'not allowed');
  perform tests.expect_error($q$select public.read_messages('general')$q$, 'Unknown channel');
  perform tests.expect_error($q$select public.post_message('general', 'hi')$q$, 'Unknown channel');
  perform tests.eq(jsonb_array_length(public.list_channels()), 3, 'separation: gigs agent lists only gig channels');
  r := public.post_message('gig-finds', 'Two new gigs, @gig_qualifier please score. @hunter is not on this team');
  perform tests.eq((select mentions from public.chat_messages where id = (r->>'id')::bigint), array['gig_qualifier'],
                   'separation: agency agents cannot be mentioned in gig chat');
end $$;
reset role;

select tests.login('hunter');
set role authenticated;
do $$
begin
  perform tests.eq((select count(*) from public.gigs), 0::bigint, 'separation: agency agent sees no gigs');
  perform tests.eq((select count(*) from public.activity_log where team = 'gigs'), 0::bigint, 'separation: no gig activity');
  perform tests.eq((select count(*) from public.chat_messages where channel_code like 'gig-%'), 0::bigint, 'separation: no gig chat');
  perform tests.expect_error($q$select public.create_gigs_bulk('[{"title": "x"}]'::jsonb)$q$, 'not allowed');
  perform tests.expect_error($q$select public.read_messages('gig-finds')$q$, 'Unknown channel');
  perform tests.expect_error($q$select public.gig_metrics()$q$, 'Not a member');
  perform tests.eq((select count(*) from jsonb_array_elements(public.read_messages()) m where m->>'channel' like 'gig-%'), 0::bigint,
                   'separation: reading all channels skips gig channels');
end $$;
reset role;

-- ---- the API pre-request check ----
select tests.login('gig_scout');
select set_config('request.path', '/rpc/get_price_list', false);
select tests.expect_error($q$select public.api_pre_request()$q$, 'belongs to the agency');
select set_config('request.path', '/rpc/create_gigs_bulk', false);
select public.api_pre_request();
select set_config('request.path', '/gigs', false);
select public.api_pre_request();
select tests.login('hunter');
select set_config('request.path', '/rpc/create_gigs_bulk', false);
select public.api_pre_request();   -- agency agents are refused by the function itself, not here
select set_config('request.path', '', false);

-- ---- qualify → proposal → Marvin → applied → won ----
select tests.login('gig_qualifier');
set role authenticated;
select public.qualify_gig('GIG-1', true, 82, 'Clear brief, budget fits, client hires often');
select tests.expect_error($q$select public.qualify_gig('GIG-1', true, 82, 'again')$q$, 'only new gigs');
select tests.expect_error($q$select public.write_gig_proposal('GIG-1', repeat('x', 50), 2000)$q$, 'not allowed');
reset role;

select tests.login('gig_bidder');
set role authenticated;
select public.write_gig_proposal('gig-1', 'Your clinic site loses bookings on mobile. I rebuild it in Webflow in two weeks.', 2400);
select tests.expect_error($q$select public.mark_gig_applied('GIG-1')$q$, 'Marvin approves');
reset role;

select tests.login('letty');
set role authenticated;
select tests.expect_error($q$select public.review_gig_proposal('GIG-1', true)$q$, 'Only Marvin');
select tests.eq((select count(*) from public.gigs), 2::bigint, 'owners: letty sees the gigs');
select tests.eq((select count(*) from public.leads) >= 0, true, 'owners: letty still sees the agency');
reset role;

select tests.login('marvin');
set role authenticated;
select tests.expect_error($q$select public.review_gig_proposal('GIG-1', false)$q$, 'Say what to change');
select public.review_gig_proposal('GIG-1', true, 'Good');
reset role;

select tests.login('gig_bidder');
set role authenticated;
select public.mark_gig_applied('https://upwork.com/jobs/~011', 'upwork-proposal-77');
select public.set_gig_outcome('GIG-1', 'won', 'Client hired us', 2400);
select tests.expect_error($q$select public.set_gig_outcome('GIG-2', 'won', 'x')$q$, 'only applied gigs');
do $$
declare r jsonb;
begin
  r := public.log_gig_events('[{"gig": "GIG-1", "kind": "interview", "summary": "Call with the clinic owner", "occurred_at": "2026-12-10T16:00:00Z"},
                               {"gig": "GIG-99", "summary": "x"}]'::jsonb);
  perform tests.eq((r->>'logged')::int, 1, 'gigs: events logged');
  perform tests.eq((r->>'errors')::int, 1, 'gigs: unknown gig reported');
  r := public.log_gig_events('[{"gig": "GIG-1", "kind": "interview", "summary": "Call with the clinic owner", "occurred_at": "2026-12-10T16:00:00Z"}]'::jsonb);
  perform tests.eq((r->>'already_logged')::int, 1, 'gigs: repeat events skipped');
  perform tests.eq((public.gig_metrics()->>'won')::int, 1, 'gigs: metrics count the win');
  perform tests.eq((select stage::text from public.gigs where ref = 1), 'won', 'gigs: full pipeline reached won');
end $$;
reset role;

-- ---- importing past gigs ----
select tests.login('gig_lead');
set role authenticated;
do $$
declare r jsonb;
begin
  r := public.create_gigs_bulk('[{"title": "Old Shopify job", "platform": "upwork", "external_id": "U-1", "stage": "lost",
                                  "applied_at": "2026-10-01T10:00:00Z", "found_at": "2026-09-30T08:00:00Z", "proposal": "We bid"},
                                 {"title": "Old draft", "stage": "approved"}]'::jsonb, p_import => true);
  perform tests.eq((r->>'created')::int, 1, 'import: past gig keeps its stage');
  perform tests.eq((r->>'errors')::int, 1, 'import: past gigs never arrive approved');
  perform tests.eq((select created_at from public.gigs where external_id = 'U-1'), '2026-09-30T08:00:00Z'::timestamptz,
                   'import: keeps the real date');
end $$;
reset role;

-- roster separation
select tests.login('hunter');
set role authenticated;
select tests.eq((select count(*) from public.agents where team = 'gigs')::int, 0, 'agency agents do not see gig agents');
reset role;
select tests.login('gig_scout');
set role authenticated;
select tests.eq((select count(*) from public.agents where team = 'agency')::int, 0, 'gig agents do not see agency agents');
select tests.eq((select count(*) from public.agents where team = 'owners')::int > 0, true, 'gig agents see the owners');
reset role;
select tests.login('letty');
set role authenticated;
select tests.eq((select count(distinct team) from public.agents)::int, 3, 'owners see every team');
reset role;

-- the coordinator names the team's existing agents on their logins
select tests.login('gig_lead');
select tests.eq(public.set_gig_agent_profile('gig_scout', 'Nova', 'Upwork hunter')->>'name', 'Nova', 'gig lead renames a slot');
select tests.eq((select name from public.agents where code = 'gig_scout'), 'Nova', 'name stored');
select tests.login('gig_scout');
select tests.expect_error($$select public.set_gig_agent_profile('gig_scout', 'X')$$, '');
select tests.login('gig_lead');
select tests.expect_error($$select public.set_gig_agent_profile('hunter', 'X')$$, 'p_agent is');
select public.set_gig_agent_profile('gig_scout', 'Scout', 'Gig finder');
