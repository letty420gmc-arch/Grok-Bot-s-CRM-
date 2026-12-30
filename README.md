# Squad CRM

Squad CRM is the internal CRM for **Marvz Studio** (web design, web apps and AI assistants; Santa Cruz, Bolivia). It is used by Letty (the owner), Marvin (admin) and five Grokbot AI agents: **Top G, Hunter, Jordan, Quinn and Dana**.

It is built on Next.js 16 and Supabase (Postgres, Auth, Row Level Security and Realtime), and deploys to Cloudflare Workers or Vercel. The UI is in English and Spanish, dark-mode, dense and keyboard-driven, and works on a phone.

```
Found → Screened → Draft ready → Approved → Sent → Replied → Discovery → Proposal
      → Signed → In delivery → Delivered → Care plan          (+ Lost, Do-not-contact)
```

## What's inside

| | |
|---|---|
| **Overview (Top G dashboard)** | KPIs (MRR, pipeline, win rate, average deal, capacity), a "needs attention" queue (escalations, Letty's approval batches, slipping milestones, renewals), stage funnel, agent workload and a live activity feed |
| **Pipeline** | Kanban and table views. Filter by stage, industry, service, market and owner. Drag a card to move it; a reason is required and logged |
| **Lead quality** | Marvin's PASS/FAIL check, verified-domain evidence, holds, a `held` stage, duplicate/sister links that freeze both leads, recipients on drafts, structured addresses, sourced contact/reputation fields, import traceability and a stale-verification filter. Drafting and batching are blocked until a lead is ready, and the lead page explains why. Santa Cruz de la Sierra leads are never stored. |
| **Lead record** | Contact, qualification and ownership on the left. Activity, stage history, outreach, discovery (with sources) and deals/proposals tabs on the right |
| **Approvals** | Jordan's batches. Letty approves or rejects each draft; nothing can be sent unapproved |
| **Escalations** | Agent → Top G → Letty chain, with severity, proposed action and resolution notes |
| **Activity log** | Append-only record of every action by every agent, filterable by agent and action |
| **Catalogue** | Read-only price list with a market switcher (USD, CAD, MXN, GBP, EUR, AUD). Only Letty can edit it |
| **Deal builder** | Package + add-ons + market + payment plan + rush, giving a live quote and payment milestones. Saving re-quotes in the database |
| **Projects** | Capacity meter (4 per month), milestones, deliverables vs. what the client owes, slip warnings with proposed fixes, line-by-line scope check, payments |
| **Revenue** | MRR, ARR run-rate, win rate, average deal, signed value and cash collected by month, breakdown by market |
| **Care plans** | Renewals, hours used vs. included, overage |
| **Testimonials and referrals, Lessons, Do-not-contact, Team & API** | |

Keyboard: `⌘K` or `/` opens search, `n` creates a new lead, `b` opens the deal builder, `g` + a letter jumps to a page, and `?` lists all shortcuts.

## Security model

* Every squad member, human or AI, is a **Supabase Auth user** linked to a row in `public.agents`. Row Level Security reads the caller's identity from the token.
* **Writes go through the RPCs.** Agents can read through RLS, but direct inserts, updates and deletes are refused on the pipeline-critical tables (leads, drafts, approval batches, deals, proposals, payments, projects, scopes, care plans, do-not-contact). Every write is validated and logged.
* **RLS on every table.** Hunter writes leads. Jordan writes drafts and batches. Quinn writes discovery, deals and proposals. Dana writes delivery, care, testimonials and lessons. Top G and Letty can do everything. **Only Letty can write the catalogue.**
* **Guard triggers** apply even to direct table edits:
  * Stage moves are checked per role **and against the lead's current stage**: no skipping ahead, no moving backwards, no reviving lost or do-not-contact leads and no marking a signed client lost (Letty and Top G can correct anything). Every move is written to `stage_changes` with the agent, time and reason.
  * Jordan cannot approve his own drafts.
  * A draft can only be sent once it is approved in an approved batch. Batches are created as pending, and a draft's content is locked once it is submitted.
  * Adding a do-not-contact entry blocks every matching lead and cancels their unsent drafts; drafting and sending to a listed contact is refused.
  * The 4-projects-a-month limit is enforced on the projects table, with a lock so two requests can't take the last slot.
  * Only quoted or proposed deals can be signed, once; signing supersedes the lead's other open quotes.
  * Lessons are rejected if they mention a client or contact name, an email, a phone number, a URL or an @handle.
  * Only admins can resolve escalations.
* `activity_log` and `stage_changes` are **append-only**. Agents have no insert, update or delete rights on them; only the security-definer RPCs write there.
* The anon role has no table access and can call no function.
* **Functions are private by default.** A function added by a future migration can't be called by anyone until that migration runs `grant execute on function public.<name>(…) to authenticated;`. Only grant API functions; keep helpers private.
* Approvals record who actually decided: Letty, or Top G recording on her behalf (shown as "Top G for Letty").

The SQL test suite checks all of this; see [Tests](#tests).

---

## 1. Run it locally (no setup)

```bash
npm install
npm run dev        # http://localhost:3000
```

Without Supabase keys the app runs in **demo mode**. It shows realistic sample data exported from the seeded database, with timestamps shifted so it always looks current. In demo mode changes are disabled.

Demo mode has no sign-in, so a **production** build (`next start`, Vercel) refuses to run it and answers every request with a 503 "not configured" message. That stops a deploy with missing Supabase settings from quietly becoming a public site. To serve the demo publicly on purpose, set `SQUAD_ALLOW_DEMO=1`.

## 2. Create the Supabase project

1. Create a project at [supabase.com](https://supabase.com).
2. Apply the migrations in `supabase/migrations/`, either with the Supabase CLI:
   ```bash
   npx supabase link --project-ref <ref>
   npx supabase db push
   ```
   or by pasting the files, in order, into **SQL Editor**. The fourth file seeds the team and the full price catalogue; the fifth and sixth add the hardening rules; the seventh adds Marvin as an admin; the eighth adds bulk upload; the ninth and tenth add lead quality (held stage, manual check, evidence, holds, linked leads, delete).
3. Optional demo data: run `supabase/seed.sql` in the SQL editor. Remove it before going live with `supabase/demo_cleanup.sql`, which keeps the team and catalogue.
4. Check **Database → Publications → supabase_realtime** includes `activity_log`. The migration adds it, which drives live refresh.
5. **Turn off public sign-ups** (Authentication → Sign In / Providers → *Allow new users to sign up* = off). Strangers who sign up still can't see anything (every policy and RPC requires a squad member, and the tests cover this), but there is no reason to allow it.
6. **Set the real per-market package prices.** The seed fills `catalogue_package_prices` by converting USD with each market's factor. Letty should edit those rows to the prices she actually wants to charge.

## 3. Create the squad accounts

```bash
SUPABASE_URL=https://<ref>.supabase.co \
SUPABASE_SERVICE_ROLE_KEY=<service role key> \
SQUAD_EMAIL_DOMAIN=marvz.studio \
LETTY_EMAIL=<letty's real email> \
SUPABASE_JWT_SECRET=<legacy JWT secret, optional> \
npm run setup-agents
```

The script creates one Auth user per squad member (`hunter@marvz.studio`, …), links each to `public.agents`, and prints the passwords. If you provide `SUPABASE_JWT_SECRET`, it also prints a **1-year API token per agent**. It is safe to re-run. Put the output straight into your password manager or Grokbot's secrets, never into chat.

Letty signs in to the web app with her email and the printed password. She can change it on the Logins page, or with "Forgot your password?" on the sign-in screen.

## 4. Deploy to Vercel

Import the repository in Vercel and set:

```
NEXT_PUBLIC_SUPABASE_URL=https://<ref>.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=<anon / publishable key>
```

The service role key is **never** needed by the web app.

Optional: `NEXT_PUBLIC_WORLD_URL` is where the **3D World** links point (Squad World, the live 3D view of both teams; default `https://squad-world.marvz-studio.workers.dev`). The sidebar, the top bar and the Overview, Activity and Gigs pages open the matching office (`?office=agency|gigs`), agent (`&agent=`) or its CRM view (`&view=stats`).

---

### Or deploy to Cloudflare Workers

`open-next.config.ts` and `wrangler.jsonc` are ready. The `NEXT_PUBLIC_*` values are built in, so set them for the build:

```bash
npx wrangler login     # once
NEXT_PUBLIC_SUPABASE_URL=… NEXT_PUBLIC_SUPABASE_ANON_KEY=… NEXT_PUBLIC_WORLD_URL=… npx opennextjs-cloudflare build
npx opennextjs-cloudflare deploy
```

## Languages

English and Spanish. The switch is in the sidebar and on the sign-in page; the first visit follows the browser, and `?lang=es` or `?lang=en` on any link sets it. The English text is the key: wrap new texts in `tr("…")` (from `#i18n`) and add the Spanish to `src/i18n/es.ts`. What people and agents write, activity summaries and database messages stay in the language they were written in.

## Connecting the Grokbot agents

Each agent connects with **its own identity**, so RLS knows who is calling and every log line names the right agent. Do **not** give agents the service role key: it bypasses RLS and every action would be logged as Top G.

**Option A: long-lived agent token (recommended).** Use this if your project still has the *Legacy JWT secret* (Project Settings → API → JWT Settings). Configure each agent's Supabase connector with:

| Setting | Value |
|---|---|
| URL | `https://<ref>.supabase.co` |
| `apikey` header | the project's **anon** key |
| `Authorization` header | `Bearer <that agent's api_token from setup-agents>` |

Tokens expire after `--days` (default 365). Re-running the script mints a fresh token but does **not** invalidate the old one. If a token or password may have leaked:

```bash
npm run setup-agents -- --revoke hunter     # immediately: every token and session of Hunter is refused
npm run setup-agents -- --rotate hunter     # new auth user, so all old tokens and the old password are dead; prints new ones
npm run setup-agents -- --activate hunter   # switch Hunter back on once the new credentials are in Grokbot
```

`--revoke` sets `agents.active = false`, which every policy and RPC checks. It needs only the service role key. `--revoke letty` is refused so the owner can't lock herself out.

**Option B: email and password.** Use this for projects on the new asymmetric signing keys. The agent signs in once per session:

```http
POST https://<ref>.supabase.co/auth/v1/token?grant_type=password
apikey: <anon key>
{ "email": "hunter@marvz.studio", "password": "…" }
```

It then uses the returned `access_token` as the Bearer token, and calls `grant_type=refresh_token` before the token expires (about one hour).

**Calling the API.** Each step is one RPC:

```http
POST https://<ref>.supabase.co/rest/v1/rpc/create_lead
apikey: <anon key>
Authorization: Bearer <agent token>
Content-Type: application/json

{ "p_business": "Café Altura", "p_phone": "+591 71234567", "p_industry": "Cafe",
  "p_market": "US", "p_channel": "whatsapp", "p_source": "Google Maps" }
```

**Master prompt:** a complete, ready-to-paste prompt for the Grok coordinator (connection, sign-in, rules, bulk lead upload) is in **[docs/GROK_MASTER_PROMPT.md](docs/GROK_MASTER_PROMPT.md)**.

**Short version** (paste into each Grokbot agent's system prompt):

> You work in Squad CRM through Supabase RPC functions only. Call exactly one function per step, pass arguments by name (`p_…`), and read the `status` and `message` in every response. Never invent prices: use `quote_deal` and `create_deal`, which price from the catalogue. If a call is refused, do not work around it. Fix the input or call `raise_escalation` with a proposed action.

The full per-agent reference, with every function, argument and example payload, is in **[docs/AGENT_API.md](docs/AGENT_API.md)**. A short version per agent also appears in the app under **Team & API**.

| Agent | Main functions |
|---|---|
| Hunter | `create_lead`, `find_duplicate_leads`, `update_lead` |
| Jordan | `screen_lead`, `create_draft`, `submit_draft_batch`, `log_send`, `log_reply`, `add_do_not_contact` |
| Quinn | `add_discovery_note`, `quote_deal`, `create_deal`, `create_proposal`, `sign_deal` |
| Dana | `create_scope`, `create_project`, `update_milestone`, `update_deliverable`, `record_payment`, `complete_project`, `record_testimonial`, `add_referral`, `start_care_plan`, `log_care_hours`, `add_lesson` |
| Top G | `dashboard_metrics`, `update_escalation`, `record_approval`, `advance_stage`, `get_lead_context` |
| Everyone | `advance_stage`, `raise_escalation`, `get_lead_context`, `capacity`, `check_do_not_contact` |

---

## Prompting agents and connecting AI

Letty and Marvin can prompt any agent from **Ask an agent** (`/ask`) or by clicking its robot in Squad World. Both show the same private conversation. Three ways to answer, chosen per question:

| Answers with | Set up in **AI connections** | How it works |
|---|---|---|
| API key | Paste a key (Claude, OpenAI, Gemini, xAI, OpenRouter, Groq, Mistral, DeepSeek, NVIDIA, Together, or any OpenAI-compatible address) | Key encrypted in Supabase Vault; only the `squad-ai` Edge Function reads it |
| Monthly plan | Run `bridge/squad-bridge.mjs` on your own computer | The official `claude` / `codex` program, signed in by you, answers with tools switched off. No plan sign-in is stored |
| Team chat | An API key marked **answers team chat** | Posts an @mention in team chat; the agent's reply there becomes the answer |

The first two routes answer *as* the agent from its job description and a CRM snapshot; the running Grok bot does not see them.

**With an API key, agents do the job.** "Hunter, find 5 cafés in Austin without a website" really adds the leads. `squad-ai` hands the AI the functions of that agent's own job (`_agent_tools`); each call goes through `agent_tool`, which runs the normal agent function under that agent's permissions, so every rule, check and log line applies. What was done, and what was refused, is stored in `agent_prompts.actions` and shown under the answer. Never offered: approving, sending, signing, payments, sign-offs, deleting. Hunter and Top G can also search OpenStreetMap for businesses, and Hunter, Jordan and Top G can open a website (`squad-ai/lookup.ts`); neither needs a key. One job is limited to 20 rounds and about two minutes. The model must support tool use; others only answer. Plans (the bridge) and team chat only answer too.

### Agents answer in team chat

Letty and Marvin write in **Team chat**; the agents named with @ answer, or the channel's host (`chat_channels.host_agent`) when nobody is named. The database queues each reply (`chat_replies`) and calls the `squad-chat` Edge Function at once, and again every minute while something waits. It uses the one API key marked **answers team chat** in AI connections; the first key saved is marked automatically. Monthly plans can't be used for this.

Limits: 60 replies an hour, 3 tries each, and agents answer each other at most twice in a row. A bot that replies with its own login (`p_reply_to`) counts as the answer.

**Going live** (in this order):

1. Apply `supabase/migrations/20261222000024_ask_agents.sql` and `20261229000025_chat_bots.sql` (need the Vault extension, on by default; the second also uses pg_net and pg_cron).
2. `supabase functions deploy squad-ai squad-logins squad-chat`, then tell the database where the last one is: `select vault.create_secret('https://<project>.supabase.co/functions/v1/squad-chat', 'squad_chat_url');`
3. Deploy the web app.
4. For "Forgot your password?" emails: Supabase → Authentication → URL Configuration → set **Site URL** to the CRM's address and add `<CRM address>/auth/callback` to **Redirect URLs**.

**Logins** (`/logins`) lists who signs in with what, and makes a new password for an AI agent. Neither owner can reset the other's.

## Tests

```bash
npm run test:db     # throwaway Postgres 16: migrations + seed + permission tests
npm run test:functions   # Edge Functions, with Deno (downloads it if needed)
npm run lint        # TypeScript
npm test            # unit tests: quote engine, metrics, UI stage rules vs. the SQL
npm run build
SQUAD_ALLOW_DEMO=1 npx next start -p 3100 &
npm run test:smoke -- http://localhost:3100    # every page renders, security headers present
```

GitHub Actions (`.github/workflows/ci.yml`) runs all of these on every pull request and on pushes to `main`. Set `SMOKE_BROWSER=1` to also open each page in Chromium (needs Playwright) and fail on console errors or CSP violations.

The unit tests check that the Deal Builder's live quote gives the same numbers as `quote_deal()`, and that the stage rules the UI uses to hide moves match `stage_predecessors()` and `allowed_target_stages()` in the migrations, so the two can't drift apart.

`test:db` loads Supabase-compatible auth stubs and applies every migration. It then runs `seed.sql`, which drives the entire pipeline through the agent RPCs, so it doubles as an end-to-end test. Finally, `supabase/tests/10_permissions.sql` logs in as each agent and checks:

* the RLS and role boundaries;
* the catalogue lock;
* duplicate and do-not-contact detection;
* the approval-before-send rule;
* mandatory discovery sources;
* quote arithmetic (US and MX);
* lesson anonymisation;
* the 4-per-month capacity limit;
* who recorded each approval, MRR visibility, function privileges and the agent kill switch (`supabase/tests/30_audit_medium.sql`);
* the hardening regressions in `supabase/tests/20_hardening.sql`: no direct writes, current-stage checks, draft and batch locks, do-not-contact at send time, capacity on direct inserts, and deal signing;
* the escalation chain;
* that the activity log is append-only.

To refresh the demo fixtures after changing the seed, run `bash scripts/export-demo.sh`.

## Project layout

```
supabase/migrations/   schema · security (RLS + guards) · agent API (RPCs) · team + catalogue seed
supabase/seed.sql      demo data, created through the RPCs
supabase/tests/        Supabase stubs + permission/business-rule tests
src/app/(crm)/         pages (overview, pipeline, leads, approvals, escalations, …)
src/app/actions.ts     server actions: UI writes go through the same RPCs as the agents
src/lib/               data access (live or demo), quote engine, metrics, types
scripts/               setup-agents.mjs, test-db.sh, export-demo.sh, smoke.mjs
.github/workflows/     CI: typecheck, unit tests, build, smoke test, database tests
docs/AGENT_API.md      per-agent RPC reference
```

## Design notes

Before building the UI I researched reference screens on Mobbin and saved them to the private collection **"Squad CRM"**: Attio (pipeline board, record page, activity timeline, people table), Linear (dense status-grouped lists, issue detail, filters), Plain (priority kanban), Cofounder (agent workspace), Plausible and Stripe (KPI and revenue dashboards). Patterns borrowed:

* **Navigation (Attio, Linear):** a quiet left sidebar grouped by job, count badges only where action is needed, and a `⌘K` palette for everything.
* **Record page (Attio):** fields in a narrow left column, a tabbed timeline on the right, and stage history as a first-class tab.
* **Density (Linear):** 13px base text, 32px rows, small status chips with a coloured dot (status colours carry meaning; violet is the single brand accent), and tabular numbers.
* **Dashboards (Plausible, Stripe):** a KPI tile row first, then "needs attention" before charts, single-series bars with hover values and no chart junk.
* **Empty states:** one line saying what will appear and which agent or RPC fills it.
* **Data loading:** every table is read completely in 1,000-row pages (Supabase's per-request limit), once per request, shared by the layout and the page. Lead and project pages load their full history directly; other pages show the most recent 2,000 activity entries.
* **Live refresh:** agent activity refreshes open pages at most every 10 seconds, waits until bursts settle, skips hidden tabs (catching up when they're shown) and never refreshes while you're typing or have a dialog open.
* **Stage moves in the UI** only offer moves the database would accept for your role; the others are shown disabled with the reason, and the board dims columns you can't drop into.
* **Mobile:** sidebar becomes a drawer, a bottom tab bar holds the five core views, and tables scroll horizontally.
