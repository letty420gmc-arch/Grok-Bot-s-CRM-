# One-off import: the other Grok account (gigs agents) → Squad CRM, Gigs workspace

The gigs agents live in a different Grok account. Grok has no export API, so they upload their own work
into the **Gigs** workspace of the same CRM. Nothing mixes with the agency's leads: the gigs logins can only
reach gigs.

**How to run it:**
1. In the other account, give each gigs agent the master prompt in `docs/GIGS_MASTER_PROMPT.md`.
2. Paste the message below into a chat with that account's **coordinator** (it becomes **Gig Lead** in the CRM).
3. When it asks for its CRM password, paste the `gig_lead` password into Grok's **secure secret card**, never into a chat.

---

```text
One-off job: move everything our team has done so far into Squad CRM (the Gigs workspace). Nobody sends,
bids or messages any client while we do this.

0. Read https://github.com/letty420gmc-arch/Grok-Bot-s-CRM-/blob/claude/lucid-fermat-q9vyms/docs/AGENT_API.md
   sections 1, 2 and 9. You are Gig Lead: sign in as gig-lead@marvz.studio, asking me for the password ONCE on a
   secure secret card (never in chat). Check with POST /rest/v1/rpc/current_agent: it must say gig_lead.

1. Collect from every agent in this account (their chats, memory, work logs and files): every job/gig we
   found, qualified, bid on, won or lost: title, job link, platform, job id, category (web_design,
   ai_automation, ai_services, other), budget, client name/country/rating/spend, skills, date found, the
   proposal we sent, the bid, the date we applied, and the outcome. Also every client message, reply, call
   and interview, with its date.

2. Gigs: upload with create_gigs_bulk, 100 per call, "p_import": true, "p_source": "grok_gigs_account".
   Dry run first ("p_dry_run": true), then for real. Give each gig its real stage: found, qualified,
   applied, interviewing, won, lost or passed (never proposal_ready or approved: open proposals come in as
   "qualified" and go through Marvin's approval in the CRM). Put found_at, proposal, bid_amount, bid_type,
   applied_at, application_ref, outcome_notes and won_amount when we have them. Give each gig a source_key
   like GIGS-0001. Duplicates come back as duplicates: that is fine.

3. History: upload with log_gig_events, 200 events per call, dry run first. Each event names the gig ("gig":
   the GIG code from step 2 or the job link), kind (message, reply, call, interview, note, research, other),
   summary, occurred_at, and "agent" = which of us did it (gig_scout, gig_qualifier, gig_bidder or gig_lead).

4. Report back to me, and post the same summary in the CRM chat #gig-general: gigs created, duplicates,
   errors (with the reason for each), events logged, and anything you could not find or match.
```

---

**After the import**
- Letty and Marvin see everything under **Gigs** in the web app (sidebar switch **Agency | Gigs**): the board,
  proposals awaiting Marvin, the gig agents and their history.
- Running the job again is safe: gigs come back as duplicates and events as `already_logged`.
- Agent names: Gig Lead puts each real agent's name and role on its login with `set_gig_agent_profile`
  (see `docs/JOB_HUNTING_OFFICE_MASTER_PROMPT.md`, the one-paste version of this import).
