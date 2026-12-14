# One-off import: Grok Bot account → Squad CRM

Grok Bot has no export API, so the bots upload their own work. They have it all: their chats,
memory and work logs, and the files on their shared cloud computer.

**How to run it:** paste the message below into a chat with **Top G** in Grok Bot. Top G is the
coordinator and can import for the whole team. When Top G asks for its CRM password on a secure
secret card, paste the `top_g` password into that card, never into the chat.

---

```text
Top G, one-off job: move everything our team has done so far into Squad CRM. Don't send any
message to any lead while you do this.

1. Connect. Read https://github.com/letty420gmc-arch/Grok-Bot-s-CRM-/blob/claude/lucid-fermat-q9vyms/docs/AGENT_API.md
   sections 1, 2 and 6.1b. Ask me for your CRM password on a secure secret card (never in chat).
   You sign in as top-g@marvz.studio. Check with POST /rest/v1/rpc/current_agent: it must answer "top_g".

2. Collect. Ask Hunter, Jordan, Quinn and Dana for everything in their chats, memory, work logs and
   files on our computer (CSV, sheets, notes):
   - every lead: business, contact, email, phone, website, instagram, city, country, industry,
     source, notes
   - every message already sent, with date, channel, recipient, subject and text
   - every reply, call, meeting and note, with date
   Give each lead an id like GROK-0001 and use it everywhere as source_key.

3. Upload the leads with create_leads_bulk, 100 rows per call: first "p_dry_run": true, then for
   real with "p_idempotency_key": "grok-import-<part>". Any lead we have ALREADY contacted gets
   "hold": true and "hold_reason": "Contacted before the CRM; see imported history", so nobody
   contacts them twice. Keep duplicates as duplicates; don't use force.

4. Upload the history with import_history, 200 events per call: dry run first, then for real.
   Put the bot who did it in "agent" (hunter, jordan, quinn or dana), and the message id or the
   thread link in external_ref or thread_url.

5. Report back to me: leads created, duplicates, held, errors (with the reason for each), events
   imported, and anything you could not find or could not match to a lead.
```

---

**After the import**
- The **Activity log** in the CRM shows the history at the dates it really happened, marked as imported.
- Leads on hold are the ones already contacted. Release each one, or move it to its real stage,
  in the normal flow.
- Running the job again is safe: leads come back as duplicates and events come back as `already_imported`.
