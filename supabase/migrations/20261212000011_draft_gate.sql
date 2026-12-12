-- =============================================================================
-- Squad CRM — 20261212000011: drafting is no longer stuck on manual_check
-- Master prompt 12 Dec 2026, audit-24 / §8 precondition 2 (PR #3 semantics).
--
-- Before: create_draft refused every lead whose manual_check was not PASS.
-- Every lead in the CRM is PENDING (Marvin has not checked any yet), so Jordan
-- could not store a single draft and the Phase 3 push skipped every row.
--
-- After, two separate gates:
--   drafting_blockers(lead) : what stops WRITING a pending draft
--       held / lost / do-not-contact stage, lead on hold, frozen relation,
--       manual_check = FAIL, domain_status UNVERIFIED, excluded region.
--       PENDING is allowed: the draft just waits for Marvin.
--   outreach_blockers(lead) : what stops a draft going to Marvin's queue,
--       being approved or being sent = drafting_blockers + manual_check <> PASS.
--
-- submit_draft_batch already used outreach_blockers. record_approval and
-- log_send now check it too, so a PASS that is withdrawn (or a freeze added
-- after submission) still stops the message.
-- set_manual_check_bulk: Marvin only, per-lead results, never run by agents.
-- =============================================================================

create or replace function public.drafting_blockers(p_lead_id uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select array_remove(array[
    case when l.stage in ('held', 'lost', 'do_not_contact') then format('lead is %s', l.stage) end,
    case when l.on_hold then format('lead is on hold (%s)', coalesce(l.hold_reason, 'no reason given')) end,
    case when public.lead_is_frozen(l.id) then 'lead is frozen by a duplicate/sister link until Marvin clears it' end,
    case when l.manual_check = 'FAIL' then 'Marvin''s manual check is FAIL' end,
    case when l.domain_status = 'UNVERIFIED' then 'domain_status is UNVERIFIED (verify the domain or mark NSC first)' end
  ], null)
  from public.leads l where l.id = p_lead_id
$$;

create or replace function public.outreach_blockers(p_lead_id uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select public.drafting_blockers(l.id)
      || case when l.manual_check = 'PENDING' then array['Marvin''s manual check is PENDING, not PASS'] else '{}'::text[] end
  from public.leads l where l.id = p_lead_id
$$;

-- -----------------------------------------------------------------------------
-- create_draft: PENDING leads can be drafted; no silent Spanish default
-- -----------------------------------------------------------------------------
create or replace function public.default_language(p_lead_id uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    nullif(l.languages[1], ''),
    case l.market_code when 'MX' then 'es' when 'US' then 'en' when 'UK' then 'en' when 'AE' then 'en'
                       when 'CA' then 'en' when 'AU' then 'en' end)
  from public.leads l where l.id = p_lead_id
$$;

create or replace function public.create_draft(
  p_lead_id         uuid,
  p_body            text,
  p_channel         outreach_channel default null,
  p_subject         text default null,
  p_language        text default null,         -- null = the lead's first language, else by market (en for US/UK/AE…)
  p_personalisation text default null,
  p_recipient       text default null          -- REQUIRED: email, @handle, contact-form/profile URL or phone
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_agent('jordan');
  v_lead record; v_id uuid; v_dnc jsonb; v_blockers text[]; v_kind text; v_lang text; v_channel outreach_channel;
  v_recipient text := nullif(trim(coalesce(p_recipient, '')), '');
begin
  select * into v_lead from public.leads where id = p_lead_id;
  if v_lead is null then raise exception 'Lead % not found', p_lead_id; end if;
  if coalesce(trim(p_body), '') = '' then raise exception 'p_body is required'; end if;
  if v_recipient is null then
    raise exception 'p_recipient is required: the exact email, @handle, contact-form URL or phone this goes to';
  end if;
  v_kind := public.recipient_kind(v_recipient);
  if v_kind is null then
    raise exception 'p_recipient "%" is not an email, @handle, http(s) URL or phone number', v_recipient;
  end if;
  v_channel := coalesce(p_channel, v_lead.channel);
  if v_channel is null then
    raise exception 'Channel required (email, whatsapp, instagram, facebook or contact_form)';
  end if;
  if v_channel::text = 'email' and v_kind <> 'email' then
    raise exception 'An email draft needs an email address as p_recipient (got %)', v_kind;
  end if;
  if v_channel::text = 'contact_form' and v_kind <> 'form_url' then
    raise exception 'A contact_form draft needs the form''s http(s) URL as p_recipient (got %)', v_kind;
  end if;

  v_dnc := public.lead_dnc_matches(p_lead_id) || public.check_do_not_contact(
             p_email => case when v_kind = 'email' then v_recipient end,
             p_phone => case when v_kind = 'phone' then v_recipient end,
             p_instagram => case when v_kind = 'handle' then v_recipient end,
             p_website => case when v_kind = 'form_url' then v_recipient end);
  if jsonb_array_length(v_dnc) > 0 then
    raise exception 'This contact is on the do-not-contact list (%). Do not write to them.', v_dnc;
  end if;
  v_blockers := public.drafting_blockers(p_lead_id);
  if cardinality(v_blockers) > 0 then
    raise exception 'Cannot draft for this lead: %', array_to_string(v_blockers, '; ');
  end if;

  v_lang := coalesce(nullif(trim(p_language), ''), public.default_language(p_lead_id));
  if v_lang is null then
    raise exception 'p_language is required: this lead has no language and its market has no default';
  end if;

  insert into public.outreach_drafts (lead_id, channel, subject, body, language, personalisation, status, created_by,
                                      recipient, recipient_kind)
  values (p_lead_id, v_channel, p_subject, p_body, v_lang, p_personalisation, 'ready', me, v_recipient, v_kind)
  returning id into v_id;

  -- the only stage effect allowed while Marvin's check is pending: found/screened → draft_ready
  if v_lead.stage in ('found', 'screened') then
    perform public._move_stage(p_lead_id, 'draft_ready', 'Personalised draft written (pending Marvin''s review)');
  end if;

  perform public.log_activity('create_draft', 'draft', v_id, p_lead_id,
    format('Draft ready for %s via %s → %s', public._lead_name(p_lead_id), v_channel, v_recipient),
    jsonb_build_object('language', v_lang, 'recipient', v_recipient, 'manual_check', v_lead.manual_check));
  return jsonb_build_object('status', 'ready', 'draft_id', v_id, 'recipient', v_recipient, 'recipient_kind', v_kind,
                            'language', v_lang,
                            'awaiting', case when v_lead.manual_check <> 'PASS'
                                             then 'Marvin''s manual check (PASS) before this can be batched' end);
end $$;

-- -----------------------------------------------------------------------------
-- record_approval / log_send re-check the lead at decision and send time
-- -----------------------------------------------------------------------------
create or replace function public.guard_draft_outreach() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_blockers text[];
begin
  if new.status in ('approved', 'sent') and new.status is distinct from old.status then
    v_blockers := public.outreach_blockers(new.lead_id);
    if cardinality(v_blockers) > 0 then
      raise exception 'Draft % cannot be % : %', new.id, new.status, array_to_string(v_blockers, '; ')
        using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_guard_draft_outreach on public.outreach_drafts;
create trigger trg_guard_draft_outreach
  before update on public.outreach_drafts
  for each row execute function public.guard_draft_outreach();

-- -----------------------------------------------------------------------------
-- set_manual_check_bulk (Marvin only): per-lead results, one bad id never
-- blocks the rest, frozen leads are reported, nothing else changes.
-- -----------------------------------------------------------------------------
create or replace function public.set_manual_check_bulk(p_lead_ids uuid[], p_result text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_out jsonb := '[]'; v_ok int := 0;
begin
  if not public.is_marvin() then
    raise exception 'Only Marvin can set the manual check' using errcode = '42501';
  end if;
  if coalesce(cardinality(p_lead_ids), 0) = 0 then raise exception 'p_lead_ids is empty'; end if;
  if cardinality(p_lead_ids) > 200 then raise exception 'At most 200 leads per call'; end if;
  foreach v_id in array p_lead_ids loop
    begin
      if p_result = 'PASS' and public.lead_is_frozen(v_id) then
        raise exception 'lead is frozen by a duplicate/sister link; clear or keep the freeze first';
      end if;
      perform public.set_manual_check(v_id, p_result, p_note);
      v_ok := v_ok + 1;
      v_out := v_out || jsonb_build_object('lead_id', v_id, 'status', 'set', 'result', upper(p_result));
    exception when others then
      v_out := v_out || jsonb_build_object('lead_id', v_id, 'status', 'error', 'error', sqlerrm);
    end;
  end loop;
  return jsonb_build_object('status', 'done', 'set', v_ok, 'total', cardinality(p_lead_ids), 'results', v_out);
end $$;

-- lead context shows both gates so agents know exactly what is pending
create or replace function public.lead_gates(p_lead_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('drafting_blockers', to_jsonb(public.drafting_blockers(p_lead_id)),
                            'outreach_blockers', to_jsonb(public.outreach_blockers(p_lead_id)),
                            'can_draft', cardinality(public.drafting_blockers(p_lead_id)) = 0,
                            'can_batch', cardinality(public.outreach_blockers(p_lead_id)) = 0)
$$;

revoke execute on function public.guard_draft_outreach() from public, anon, authenticated;
revoke execute on function public.set_manual_check_bulk(uuid[], text, text) from public, anon;
grant execute on function
  public.drafting_blockers(uuid), public.outreach_blockers(uuid), public.default_language(uuid), public.lead_gates(uuid),
  public.create_draft(uuid, text, outreach_channel, text, text, text, text),
  public.set_manual_check_bulk(uuid[], text, text)
to authenticated, service_role;
