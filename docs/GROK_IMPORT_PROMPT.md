# One-off import: Grok Bot account → Squad CRM

Grok Bot has no export API, so the bots upload their own work. They have it all: their chats,
memory and work logs, and the files on their shared cloud computer.

**How to run it:** paste the message below into a chat with **Top G** in Grok Bot. Top G coordinates.
**Hunter** uploads the leads, because only Hunter's login may create leads. **Top G** uploads the history.
Each of them asks for its own CRM password on a secure secret card: paste the `hunter` and `top_g`
passwords into those cards, never into a chat.

---

```text
Top G, one-off job: move everything our team has done so far into Squad CRM. Nobody sends any message
to any lead while we do this.

0. Read https://github.com/letty420gmc-arch/Grok-Bot-s-CRM-/blob/claude/lucid-fermat-q9vyms/docs/AGENT_API.md
   sections 1, 2 and 6.1b. Each bot signs in with its OWN CRM login, which it asks me for on a secure
   secret card (never in chat). Check with POST /rest/v1/rpc/current_agent.

1. Collect. Ask Hunter, Jordan, Quinn and Dana for everything in their chats, memory, work logs and
   files on our computer (CSV, sheets, notes):
   - every lead: business, contact, email, phone, website, instagram, city, country, industry,
     source, notes
   - every message already sent, with date, channel, recipient, subject and text
   - every reply, call, meeting and note, with date
   Give each lead an id like GROK-0001 and use it everywhere as source_key.

2. Leads: HUNTER uploads them with create_leads_bulk (hunter@marvz.studio), 100 rows per call, first
   with "p_dry_run": true, then for real with "p_idempotency_key": "grok-import-<part>". Any lead we
   have ALREADY contacted gets "hold": true and "hold_reason": "Contacted before the CRM; see imported
   history", so nobody contacts it twice. Keep duplicates as duplicates; don't use force.

3. History: YOU (Top G, top-g@marvz.studio) upload it with import_history, 200 events per call: dry run
   first, then for real. Put the bot who did the work in "agent" (hunter, jordan, quinn or dana), and
   the message id or thread link in external_ref or thread_url.

4. Report back to me, and post the same summary in the CRM team chat #ops: leads created, duplicates,
   held, errors (with the reason for each), events imported, and anything you could not find or match.
```

---

**After the import**
- The **Activity log** in the CRM shows the history at the dates it really happened, marked as imported.
- Leads on hold are the ones already contacted. Release each one with `set_lead_hold` (Hunter or Marvin), then move it to its real stage.
- Running the job again is safe: leads come back as duplicates and events come back as `already_imported`.
