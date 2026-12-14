-- Sales-style check for outreach drafts and gig proposals.
-- Letty's rule: every message is direct-response and salesy: a hook in the first line, the prospect's pain,
-- what that pain is costing them (lost money, customers, bookings), and one easy next step.
-- The check never blocks anything: it adds "style:" warnings that Marvin sees next to the draft,
-- and agents can run it on their own text before submitting.

create or replace function public.sales_style_check(p_body text, p_subject text default null) returns text[]
language plpgsql immutable set search_path = public as $$
declare
  b text := btrim(coalesce(p_body, ''));
  rest text; first_sentence text; tail text;
  n_words int; n_first int; n_you int; n_me int;
  w text[] := '{}';
begin
  if b = '' then return array['style: the message is empty']; end if;

  -- the opening, after any greeting ("Hi Sam," / "Hola Ana,")
  rest := regexp_replace(b, '^\s*(hi|hey|hello|dear|hola|buenas|good (morning|afternoon|evening))\M[^,\n!.]{0,40}[,!.]?\s*', '', 'i');
  first_sentence := coalesce(substring(rest from '^[^.!?\n]+'), rest);
  n_first := coalesce(array_length(regexp_split_to_array(btrim(first_sentence), '\s+'), 1), 0);
  n_words := coalesce(array_length(regexp_split_to_array(b, '\s+'), 1), 0);
  tail := right(b, 240);

  if rest ~* '^(i hope|hope (you|this|all)|my name is|i am |i''m |i wanted to|i am writing|i''m writing|i came across|we are |we''re |just (wanted|reaching|checking)|allow me|i would like|i''d like|i''m reaching|i am reaching|i saw your|let me introduce|thank you for your time|espero que|mi nombre es)' then
    w := array_append(w, 'style: weak opening: the first line must be a hook about THEIR business (a problem, a number, a result they want), not pleasantries or who we are');
  elsif n_first > 25 then
    w := array_append(w, format('style: the first sentence is %s words: make the hook one short, punchy line', n_first));
  end if;

  if b !~* '(los(e|es|ing|t)\M|miss(ing|ed|es)?\M|leav(e|es|ing)\M|walk(s|ing)? (out|away)|cost(s|ing)?\M|wast(e|ed|es|ing)|leak|slip(ping|s)? (away|through)|fall(ing)? behind|competitor|can''t find|cannot find|invisible|bounce|drop(ping|s)? off|frustrat|struggl|problem|broken|outdated|slow|no one|nobody|pierde|perdiendo)' then
    w := array_append(w, 'style: no pain: name the problem they have right now (outdated site, missed calls, no bookings, invisible on Google…)');
  end if;

  if b !~* '(los(e|es|ing|t)|miss(ing|ed|es)?|leav(e|es|ing)|cost(s|ing)?|wast(e|ed|es|ing)|leak|slip|pierde|perdiendo)[^.!?\n]{0,90}(\$|€|£|\d|money|revenue|sales|customers|clients|bookings|orders|leads|calls|jobs|patients|dinero|clientes|ventas)'
     and b !~* '(\$|€|£|\d)[^.!?\n]{0,60}(a|per|every|each|/) ?(month|mo|week|year|day)' then
    w := array_append(w, 'style: doesn''t show what it is costing them: tie the problem to lost money, customers or bookings, with a number if you can');
  end if;

  if tail !~ '\?' and tail !~* '(reply|call|book|minutes?|\mmin\M|chat|calendar|link|send (you|it|over)|show you|worth (a|it)|open to|interested|let me know|want me to|should i|responde|llamada)' then
    w := array_append(w, 'style: no clear next step: end with one easy yes/no question (e.g. "Worth a 10-minute call this week?")');
  end if;

  select count(*) into n_you from regexp_matches(b, '\m(you|your|yours|you''re|you''ll|tu|tus|usted|su|sus)\M', 'gi');
  select count(*) into n_me from regexp_matches(b, '\m(i|we|our|ours|my|me|us|i''m|we''re|i''ve|we''ve|nosotros|nuestro|nuestra|yo|mi)\M', 'gi');
  if n_me > n_you then
    w := array_append(w, format('style: talks about us (%s times) more than about them (%s): make it about their business and their money', n_me, n_you));
  end if;

  if n_words > 180 then
    w := array_append(w, format('style: %s words: cold messages land better under ~150; cut everything that isn''t hook, pain, cost, proof or the ask', n_words));
  end if;

  if p_subject is not null and length(btrim(p_subject)) > 60 then
    w := array_append(w, 'style: subject over 60 characters: make it short and curiosity-driven');
  end if;
  return w;
end $$;
revoke all on function public.sales_style_check(text, text) from public, anon;
grant execute on function public.sales_style_check(text, text) to authenticated, service_role;

-- Marvin's review warnings now include the style check.
create or replace function public.draft_review_warnings(p_draft_id uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select array_remove(array[
    case when k.email_is_freemail or split_part(lower(d.recipient), '@', 2) in ('gmail.com', 'yahoo.com', 'outlook.com', 'hotmail.com',
                                                                                  'aol.com', 'icloud.com', 'live.com')
         then 'free-mail address (gmail/yahoo/outlook…): Marvin decides if this is the business''s real inbox' end,
    case when d.revision_of is not null then format('revision v%s: Marvin''s earlier feedback was "%s"', d.version, d.marvin_feedback) end,
    case when d.touch_type = 'follow_up' then format('follow-up (due %s): separate approval', d.follow_up_due_on) end,
    case when l.proof_level = 'LOOSE' then 'Hunter''s evidence is LOOSE' end
  ], null) || public.sales_style_check(d.body, d.subject)
    from public.outreach_drafts d
    join public.leads l on l.id = d.lead_id
    left join public.contacts k on k.id = l.contact_id
   where d.id = p_draft_id and public.is_member()
$$;

-- Gig agents may self-check proposals too.
create or replace function public.api_pre_request() returns void
language plpgsql stable security definer set search_path = public as $$
declare v_path text := coalesce(current_setting('request.path', true), '');
begin
  if v_path like '/rpc/%' and coalesce(public.current_team() = 'gigs', false)
     and split_part(substr(v_path, 6), '?', 1) not in (
       'create_gigs_bulk', 'update_gig', 'qualify_gig', 'write_gig_proposal', 'mark_gig_applied',
       'set_gig_outcome', 'log_gig_events', 'gig_metrics', 'post_message', 'read_messages',
       'list_channels', 'current_agent', 'current_team', 'sales_style_check') then
    raise exception 'The gigs team cannot use %: it belongs to the agency workspace', substr(v_path, 6)
      using errcode = '42501';
  end if;
end $$;
