-- =============================================================================
-- Squad CRM — 20261212000014: Marvin is the sole approver (§0.2, §4.A9)
--
-- Letty is a human co-owner of the app with NO approval authority of any kind;
-- Top G and every agent are non-approvers too. From this migration:
--   is_owner() / is_admin()  → Marvin only (catalogue, team, approvals,
--                              manual check, stage corrections, money views)
--   is_coordinator()         → Top G or Marvin: triage escalations only
--   allowed_target_stages    → Letty and Top G move no leads
--   record_approval          → Marvin only, logged under his name
--   escalations              → agents raise; Top G reviews, resolves routine
--                              ones or passes them to Marvin ('with_marvin');
--                              only Marvin closes an escalation passed to him
--   dashboard_metrics        → *_letty counters replaced by awaiting_owner_approval,
--                              drafts_awaiting_owner, escalations_for_owner
-- Letty's account is NOT deleted here: supabase/manual/remove_letty_account.sql
-- holds two options for Marvin to choose; it is not a migration and never runs
-- automatically.
-- =============================================================================

alter type escalation_status rename value 'with_letty' to 'with_marvin';

create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select public.current_agent() = 'marvin'
$$;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select public.current_agent() = 'marvin'
$$;

create or replace function public.is_coordinator() returns boolean
language sql stable security definer set search_path = public as $$
  select public.current_agent() in ('top_g', 'marvin')
$$;

create or replace function public.allowed_target_stages(p_agent text) returns pipeline_stage[]
language sql immutable as $$
  select case p_agent
    -- Letty and Top G move no leads: Marvin is the only human who decides (12 Dec 2026)
    when 'marvin' then enum_range(null::pipeline_stage)
    when 'hunter' then array['held', 'found', 'lost', 'do_not_contact']::pipeline_stage[]
    when 'jordan' then array['held', 'found', 'screened', 'draft_ready', 'sent', 'replied', 'lost', 'do_not_contact']::pipeline_stage[]
    when 'quinn'  then array['replied', 'discovery', 'proposal', 'signed', 'lost', 'do_not_contact']::pipeline_stage[]
    when 'dana'   then array['signed', 'in_delivery', 'delivered', 'care_plan', 'lost', 'do_not_contact']::pipeline_stage[]
    else array[]::pipeline_stage[]
  end
$$;

create or replace function public.guard_draft() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_batch batch_status;
begin
  if tg_op = 'INSERT' then
    if new.status not in ('draft', 'ready') or new.batch_id is not null then
      raise exception 'New drafts start as draft/ready outside any batch (use create_draft, then submit_draft_batch)'
        using errcode = '42501';
    end if;
    if nullif(trim(coalesce(new.recipient, '')), '') is null then
      raise exception 'Drafts need a recipient (email, @handle, contact-form URL or phone)' using errcode = '23514';
    end if;
    return new;
  end if;

  -- What Marvin reviewed is what goes out: content and recipient are frozen once submitted.
  if old.status in ('in_batch', 'approved', 'sent')
     and (new.lead_id, new.channel, new.language, new.subject, new.body, new.personalisation, new.recipient)
         is distinct from (old.lead_id, old.channel, old.language, old.subject, old.body, old.personalisation, old.recipient) then
    raise exception 'Draft % is %: its content is locked. Write a new draft instead.', old.id, old.status
      using errcode = '42501';
  end if;
  if old.status in ('approved', 'sent') and new.batch_id is distinct from old.batch_id then
    raise exception 'Draft % is %: it cannot be moved to another batch', old.id, old.status using errcode = '42501';
  end if;

  if new.status is not distinct from old.status then
    return new;
  end if;

  if old.status = 'sent' then
    raise exception 'Draft % was already sent; sent drafts are final', old.id using errcode = '42501';
  end if;

  if new.status = 'approved' and not public.is_admin() then
    raise exception 'Only Marvin can approve or reject outreach' using errcode = '42501';
  end if;
  if new.status = 'rejected' and not public.is_admin()
     and coalesce(current_setting('squad.dnc_cleanup', true), '') <> 'on' then
    raise exception 'Only Marvin can approve or reject outreach' using errcode = '42501';
  end if;

  if new.status = 'sent' then
    select b.status into v_batch from public.approval_batches b where b.id = new.batch_id;
    if old.status <> 'approved' or v_batch is null or v_batch not in ('approved', 'partially_approved') then
      raise exception 'Draft % cannot be sent: it is not approved in an approved batch', new.id;
    end if;
  end if;
  return new;
end $$;

create or replace function public.guard_batch() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if not public.is_admin()
       and (new.status <> 'pending' or new.decided_by is not null or new.decided_at is not null) then
      raise exception 'Only Marvin can decide an approval batch: new batches start as pending'
        using errcode = '42501';
    end if;
    return new;
  end if;
  if new.status is distinct from old.status then
    if not public.is_admin() then
      raise exception 'Only Marvin can decide an approval batch' using errcode = '42501';
    end if;
    if old.status <> 'pending' then
      raise exception 'Batch #% was already decided (%)', old.ref, old.status;
    end if;
  end if;
  return new;
end $$;

create or replace function public.record_approval(
  p_batch_id     uuid,
  p_approved_ids uuid[] default null,     -- null = approve everything in the batch
  p_rejected_ids uuid[] default '{}',
  p_note         text default null,
  p_feedback     jsonb default '{}'       -- optional { "<draft_id>": "change X" }
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_agent(variadic array[]::text[]);   -- admins only = Marvin only
  v_who text := coalesce((select name from public.agents where code = me), me);
  v_ref bigint; v_status batch_status; v_appr int; v_rej int; d record;
begin
  select ref, status into v_ref, v_status from public.approval_batches where id = p_batch_id for update;
  if v_ref is null then raise exception 'Batch % not found', p_batch_id; end if;
  if v_status <> 'pending' then raise exception 'Batch #% already decided (%)', v_ref, v_status; end if;

  for d in select * from public.outreach_drafts where batch_id = p_batch_id and status = 'in_batch' loop
    if d.id = any(coalesce(p_rejected_ids, '{}')) or (p_approved_ids is not null and not d.id = any(p_approved_ids)) then
      update public.outreach_drafts set status = 'rejected', reviewer_note = coalesce(p_feedback->>d.id::text, p_note)
      where id = d.id;
    else
      update public.outreach_drafts set status = 'approved', approved_by = me, approved_at = now(),
             reviewer_note = p_feedback->>d.id::text
      where id = d.id;
      perform public._move_stage(d.lead_id, 'approved', format('Approved by %s in batch #%s', v_who, v_ref));
    end if;
  end loop;

  select count(*) filter (where status = 'approved'), count(*) filter (where status = 'rejected')
    into v_appr, v_rej from public.outreach_drafts where batch_id = p_batch_id;

  update public.approval_batches
     set status = case when v_rej = 0 then 'approved' when v_appr = 0 then 'rejected' else 'partially_approved' end::batch_status,
         decided_by = me, decided_at = now(), note = coalesce(p_note, note)
   where id = p_batch_id;

  perform public.log_activity('record_approval', 'batch', p_batch_id, null,
    format('Batch #%s decided by %s: %s approved, %s rejected', v_ref, v_who, v_appr, v_rej),
    jsonb_build_object('approved', v_appr, 'rejected', v_rej, 'note', p_note, 'decided_by', me));
  return jsonb_build_object('status', 'decided', 'batch_ref', v_ref, 'approved', v_appr, 'rejected', v_rej,
                            'decided_by', me);
end $$;

create or replace function public.log_send(p_draft_id uuid, p_external_ref text default null, p_sent_at timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('jordan'); d record; v_stage pipeline_stage; v_dnc jsonb;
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

  update public.outreach_drafts set status = 'sent', sent_by = me, sent_at = coalesce(p_sent_at, now()),
         external_ref = p_external_ref where id = p_draft_id;

  perform public._move_stage(d.lead_id, 'sent', format('Outreach sent via %s', d.channel));
  if v_stage in ('approved', 'sent') then
    update public.leads set next_action = 'Follow up if no reply', next_action_at = now() + interval '3 days'
     where id = d.lead_id;
  end if;

  perform public.log_activity('log_send', 'draft', p_draft_id, d.lead_id,
    format('Sent %s outreach to %s', d.channel, public._lead_name(d.lead_id)),
    jsonb_build_object('external_ref', p_external_ref));
  return jsonb_build_object('status', 'sent', 'draft_id', p_draft_id, 'lead_id', d.lead_id);
end $$;

create or replace function public.dashboard_metrics() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb; v_won int; v_lost int; v_money boolean;
begin
  if not public.is_member() then raise exception 'Not a registered Squad CRM agent' using errcode = '42501'; end if;
  v_money := public.is_admin() or public.current_agent() = 'dana';   -- same readers as care_subscriptions
  select count(*) filter (where status = 'signed'), count(*) filter (where status = 'lost')
    into v_won, v_lost from public.deals;
  select jsonb_build_object(
    'mrr_usd', case when v_money then (select coalesce(sum(monthly_usd), 0) from public.care_subscriptions
                where status = 'active' and (included_until is null or included_until <= current_date)) end,
    'committed_mrr_usd', case when v_money then
                (select coalesce(sum(monthly_usd), 0) from public.care_subscriptions where status = 'active') end,
    'pipeline_value_usd', (select coalesce(sum(one_off_total_usd), 0) from public.deals where status in ('draft', 'quoted', 'proposed')),
    'win_rate', case when v_won + v_lost = 0 then null else round(v_won::numeric / (v_won + v_lost), 3) end,
    'avg_deal_usd', (select round(avg(one_off_total_usd), 0) from public.deals where status = 'signed'),
    'stage_counts', (select jsonb_object_agg(stage, n) from (select stage, count(*) n from public.leads group by stage) s),
    'open_escalations', (select count(*) from public.escalations where status in ('open', 'in_review', 'with_marvin')),
    'escalations_for_owner', (select count(*) from public.escalations where status = 'with_marvin'),
    'awaiting_owner_approval', (select count(*) from public.approval_batches where status = 'pending'),
    'drafts_awaiting_owner', (select count(*) from public.outreach_drafts where status = 'in_batch'),
    'slipping_milestones', (select count(*) from public.milestones
                            where status = 'slipped' or (status <> 'done' and due_date < current_date)),
    'capacity', public.capacity(current_date),
    'renewals_next_30d', (select count(*) from public.care_subscriptions
                          where status = 'active' and renewal_date <= current_date + 30)
  ) into v;
  return v;
end $$;

-- -----------------------------------------------------------------------------
-- Escalations: Top G coordinates, Marvin decides
-- -----------------------------------------------------------------------------
create or replace function public.guard_escalation() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if not public.is_coordinator() then
      new.raised_by := public.current_agent();
      new.status := 'open';
      new.assigned_to := 'top_g';
    end if;
    return new;
  end if;
  if not public.is_coordinator() then
    raise exception 'Only Top G (triage) or Marvin can update escalations' using errcode = '42501';
  end if;
  if old.status = 'with_marvin' and new.status in ('resolved', 'dismissed') and not public.is_marvin() then
    raise exception 'This escalation is with Marvin: only Marvin can close it' using errcode = '42501';
  end if;
  return new;
end $$;

drop policy if exists escalations_update on public.escalations;
create policy escalations_update on public.escalations for update to authenticated
  using (public.is_coordinator()) with check (public.is_coordinator());

drop function if exists public.raise_escalation(text, text, escalation_severity, uuid, uuid, text);
create function public.raise_escalation(
  p_title           text,
  p_detail          text default null,
  p_severity        escalation_severity default 'medium',
  p_lead_id         uuid default null,
  p_project_id      uuid default null,
  p_proposed_action text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('hunter', 'jordan', 'quinn', 'dana', 'top_g'); v_id uuid; v_ref bigint;
        v_to_owner boolean;
begin
  v_to_owner := me = 'top_g';
  insert into public.escalations (lead_id, project_id, raised_by, title, detail, proposed_action, severity,
                                  status, assigned_to)
  values (p_lead_id, p_project_id, me, p_title, p_detail, p_proposed_action, coalesce(p_severity, 'medium'),
          case when v_to_owner then 'with_marvin' else 'open' end::escalation_status,
          case when v_to_owner then 'marvin' else 'top_g' end)
  returning id, ref into v_id, v_ref;
  perform public.log_activity('raise_escalation', 'escalation', v_id, p_lead_id,
    format('Escalation E-%s (%s): %s', v_ref, coalesce(p_severity, 'medium'), p_title),
    jsonb_build_object('detail', p_detail, 'proposed_action', p_proposed_action));
  return jsonb_build_object('status', case when v_to_owner then 'with_marvin' else 'open' end,
                            'escalation_id', v_id, 'ref', 'E-' || v_ref,
                            'assigned_to', case when v_to_owner then 'marvin' else 'top_g' end);
end $$;

create or replace function public.update_escalation(
  p_escalation_id uuid,
  p_action        text,               -- 'review' | 'escalate_to_owner' | 'resolve' | 'dismiss'
  p_notes         text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('top_g'); e record;     -- Top G triages; Marvin (admin) may too
        v_action text := case p_action when 'escalate_to_letty' then 'escalate_to_owner' else p_action end;
begin
  select * into e from public.escalations where id = p_escalation_id;
  if e is null then raise exception 'Escalation % not found', p_escalation_id; end if;

  case v_action
    when 'review' then
      update public.escalations set status = 'in_review', top_g_notes = coalesce(p_notes, top_g_notes) where id = e.id;
    when 'escalate_to_owner' then
      update public.escalations set status = 'with_marvin', assigned_to = 'marvin',
             top_g_notes = coalesce(p_notes, top_g_notes) where id = e.id;
    when 'resolve' then
      if coalesce(trim(p_notes), '') = '' then raise exception 'Resolution notes are required'; end if;
      update public.escalations set status = 'resolved', resolution_notes = p_notes, resolved_by = me,
             resolved_at = now() where id = e.id;
    when 'dismiss' then
      update public.escalations set status = 'dismissed', resolution_notes = p_notes, resolved_by = me,
             resolved_at = now() where id = e.id;
    else raise exception 'Unknown action % (review, escalate_to_owner, resolve, dismiss)', p_action;
  end case;

  perform public.log_activity('update_escalation', 'escalation', e.id, e.lead_id,
    format('E-%s %s: %s', e.ref, replace(v_action, '_', ' '), e.title) || coalesce(' — ' || p_notes, ''),
    jsonb_build_object('action', v_action));
  return jsonb_build_object('status', v_action, 'escalation_id', e.id);
end $$;

-- -----------------------------------------------------------------------------
-- Team directory text matches the rules
-- -----------------------------------------------------------------------------
update public.agents set title = 'Co-owner (no approvals)',
       description = 'Human co-owner of the app. Reads the CRM; has no approval authority (drafts, batches, pricing, escalations, lead actions).'
 where code = 'letty';
update public.agents set title = 'Owner · sole approver',
       description = 'Sole approver: outreach batches, manual check, pricing and catalogue, escalations passed by Top G, team.'
 where code = 'marvin';
update public.agents set description = 'Coordinates the agents, triages escalations and passes decisions to Marvin. Never approves anything.'
 where code = 'top_g';
update public.agents set description = 'Re-screens leads, writes personalised drafts, batches them for Marvin, sends only Marvin-approved ones and logs them.'
 where code = 'jordan';

grant execute on function public.is_coordinator(), public.raise_escalation(text, text, escalation_severity, uuid, uuid, text)
  to authenticated, service_role;
