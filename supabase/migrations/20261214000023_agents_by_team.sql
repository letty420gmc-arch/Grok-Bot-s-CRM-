-- Workspace separation for the roster: the agency sees agency agents and the owners, the gigs team sees
-- gig agents and the owners, Letty and Marvin see everyone.
drop policy if exists agents_read on public.agents;
create policy agents_read on public.agents for select to authenticated
  using (public.current_team() is not null
         and (public.current_team() = 'owners' or team = 'owners' or team = public.current_team()));

-- The gigs team's coordinator connects the team's EXISTING agents: each CRM login (gig_lead, gig_scout,
-- gig_qualifier, gig_bidder) takes the real agent's name and role. Logins and codes never change.
create or replace function public.set_gig_agent_profile(p_agent text, p_name text, p_title text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare me text := public.require_gig_agent('gig_lead');
begin
  if p_agent not in ('gig_lead', 'gig_scout', 'gig_qualifier', 'gig_bidder') then
    raise exception 'p_agent is gig_lead, gig_scout, gig_qualifier or gig_bidder' using errcode = '22023';
  end if;
  if nullif(btrim(p_name), '') is null or length(btrim(p_name)) > 40 then
    raise exception 'p_name is the agent''s real name (1-40 characters)' using errcode = '22023';
  end if;
  update agents set name = btrim(p_name), title = coalesce(nullif(btrim(p_title), ''), title) where code = p_agent;
  perform public.log_activity('set_gig_agent_profile', 'agent', null, null,
    p_agent || ' is now ' || btrim(p_name) || coalesce(' (' || nullif(btrim(p_title), '') || ')', ''), '{}');
  return (select jsonb_build_object('agent', code, 'name', name, 'title', title) from agents where code = p_agent);
end $$;
revoke all on function public.set_gig_agent_profile(text, text, text) from public, anon;
grant execute on function public.set_gig_agent_profile(text, text, text) to authenticated, service_role;

create or replace function public.api_pre_request() returns void
language plpgsql stable security definer set search_path = public as $$
declare v_path text := coalesce(current_setting('request.path', true), '');
begin
  if v_path like '/rpc/%' and coalesce(public.current_team() = 'gigs', false)
     and split_part(substr(v_path, 6), '?', 1) not in (
       'create_gigs_bulk', 'update_gig', 'qualify_gig', 'write_gig_proposal', 'mark_gig_applied',
       'set_gig_outcome', 'log_gig_events', 'gig_metrics', 'post_message', 'read_messages',
       'list_channels', 'current_agent', 'current_team', 'sales_style_check', 'set_gig_agent_profile') then
    raise exception 'The gigs team cannot use %: it belongs to the agency workspace', substr(v_path, 6)
      using errcode = '42501';
  end if;
end $$;
