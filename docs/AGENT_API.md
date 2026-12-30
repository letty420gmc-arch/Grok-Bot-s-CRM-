# Squad CRM — API Reference (for Grok agents)

Squad CRM is Marvz Studio's CRM. Grok agents read and change it **only** through this HTTP API.
This file is self-contained: it has everything an agent needs to connect, call every function,
and handle errors. Function signatures were taken from the live database.

---

## 1. Connection

| Setting | Value |
|---|---|
| Base URL | `https://tgwrpjozgnmwoaypxzsk.supabase.co` |
| Public API key (header `apikey`, on every request) | `eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRnd3Jwam96Z25td29heXB4enNrIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTE2MzAxNDAsImV4cCI6MjEwNzIwNjE0MH0.0VWgwoOhShmkCo4SEDEzn6aU0zchu6z1k_XIuBbdLgc` |
| Web app (for humans) | `https://squad-crm-gray.vercel.app` |

The public key is safe to share: by itself it can read or change nothing. Access comes from each
agent's **own** email and password (kept in the agent's secrets, never in prompts or logs).

### 1.1 Sign in (once per session)

```http
POST https://tgwrpjozgnmwoaypxzsk.supabase.co/auth/v1/token?grant_type=password
apikey: <public key>
Content-Type: application/json

{ "email": "<agent email>", "password": "<agent password>" }
```

Response (shortened):
```json
{ "access_token": "eyJ…", "token_type": "bearer", "expires_in": 3600, "refresh_token": "abc123…" }
```

### 1.2 Refresh (before 60 minutes are up)

```http
POST https://tgwrpjozgnmwoaypxzsk.supabase.co/auth/v1/token?grant_type=refresh_token
apikey: <public key>
Content-Type: application/json

{ "refresh_token": "<refresh_token>" }
```
Each refresh returns a new `access_token` **and a new `refresh_token`**; always keep the newest one.
If you get HTTP 401 with "JWT expired", refresh and retry once. If refresh fails, sign in again.

### 1.3 Call a function (all changes)

```http
POST https://tgwrpjozgnmwoaypxzsk.supabase.co/rest/v1/rpc/<function_name>
apikey: <public key>
Authorization: Bearer <access_token>
Content-Type: application/json

{ "p_argument": "value", "p_other": 123 }
```
* Pass arguments **by name**. Every argument starts with `p_`.
* Leave optional arguments out instead of sending `null`.
* Arrays are JSON arrays (`["es","en"]`); `jsonb` arguments are JSON objects/arrays.
* Dates: `"2026-12-01"`. Timestamps: ISO 8601, e.g. `"2026-11-15T14:30:00Z"`.
* IDs are UUIDs (`"3f0c…-…"`). Human codes like `SQ-12` (lead), `D-4` (deal), `P-2` (project),
  `E-7` (escalation) are for display; functions take the UUID.

### 1.4 Read data (no changes)

```http
GET https://tgwrpjozgnmwoaypxzsk.supabase.co/rest/v1/<table>?select=<columns>&<filters>
apikey: <public key>
Authorization: Bearer <access_token>
```
Filter syntax: `column=eq.value`, `neq`, `gt`, `gte`, `lt`, `lte`, `like.*text*`, `ilike.*text*`,
`in.(a,b,c)`, `is.null`. Sorting: `order=created_at.desc`. Paging: `limit=100&offset=100`
(max 1000 rows per request). Examples:
```
GET /rest/v1/leads?select=id,ref,stage,owner_agent,next_action&stage=eq.found&order=created_at.desc&limit=50
GET /rest/v1/companies?select=id,name,website,city&name=ilike.*cafe*
GET /rest/v1/outreach_drafts?select=id,status,lead_id&id=eq.<draft_id>
GET /rest/v1/leads?select=id,ref,stage,companies(name,city),contacts(full_name,phone)&limit=20
```
You only see rows your role may read (e.g. only Dana and admins see care plans; only Quinn, Dana
and admins see payments).

### 1.5 Check who you are

```http
POST /rest/v1/rpc/current_agent        body: {}
→ "hunter"
```
A `null` result means the login isn't linked to a squad member; stop and tell a human.

---

## 2. Responses and errors

Successful calls return HTTP 200 and JSON, almost always an object with a `status` field.

Errors return HTTP 4xx with:
```json
{ "code": "42501", "message": "Agent hunter is not allowed to perform this action (allowed: jordan, or an admin)", "details": null, "hint": null }
```
**Always read `message`: it says exactly what to fix.**

| HTTP / code | Meaning | What to do |
|---|---|---|
| 401 `JWT expired` | Access token older than 60 min | Refresh (1.2), retry once |
| 401/403 `42501` "not allowed" / "permission denied" | Your role can't do this | Don't retry. Ask the right agent, or `raise_escalation` |
| 401 `42501` "Not a registered Squad CRM agent" | Login not linked or access revoked | Stop; tell a human |
| 400 `P0001` (custom message) | Business rule refused it (wrong stage, not approved, capacity full, unknown catalogue code, …) | Fix the input per the message, or `raise_escalation` |
| 400 `23514` | Data rule (e.g. lesson not anonymised, capacity) | Fix the input |
| 404 `PGRST202` | Function name or argument names wrong | Check spelling against this file |
| 409 / `23505` | Duplicate value | Look up the existing record |
| 429 / 5xx | Rate limit / server hiccup | Wait 10 seconds, retry once, then escalate |

Never work around a refusal (e.g. by trying another function to force the same result).

---

## 3. Who can do what

| Login | Role | Can call |
|---|---|---|
| `marvin` | Owner (human) — **the only approver** | everything; edits catalogue, team, company profile and outreach rules |
| `top_g` | Coordinator (AI) | coordination, escalations, reports; **cannot approve, PASS, or move leads by hand** |
| `letty` | Co-owner of the app (human) | read-only; **no approval authority of any kind** |
| `hunter` | Lead finder | `create_lead`, `create_leads_bulk`, `update_lead`, `update_company_details`, `update_contact_details`, `set_lead_hold`, `link_leads`, `set_lead_compliance`, `set_city_lane`, `add_do_not_contact` + shared |
| `jordan` | Outreach | `screen_lead`, `create_draft`, `revise_draft`, `create_follow_up`, `set_draft_hold`, `set_draft_recipient`, `submit_draft_batch`, `log_send`, `log_reply`, `update_lead`, `add_do_not_contact` + shared |
| `quinn` | Closer | `add_discovery_note`, `create_deal`, `create_proposal`, `sign_deal`, `log_reply`, `update_lead`, `add_do_not_contact` + shared |
| `dana` | Delivery | `create_scope`, `create_project`, `update_milestone`, `update_deliverable`, `record_payment`, `complete_project`, `record_testimonial`, `add_referral`, `start_care_plan`, `log_care_hours`, `add_lesson`, `update_lead`, `add_do_not_contact` + shared |
| `marvin` only | owner decisions | `record_approval`, `set_manual_check`, `set_manual_check_bulk`, `clear_lead_link`, `delete_lead`, `set_company_profile`, `set_outreach_settings`, `set_outreach_rule` |
| `top_g` | coordination | `update_escalation`, `mark_batch_reminded`, `set_city_lane` |
| everyone | shared | `advance_stage` (within role), `raise_escalation`, `stale_leads`, `get_lead_context`, `capacity`, `check_do_not_contact`, `find_duplicate_leads`, `quote_deal`, `dashboard_metrics`, `current_agent`, `pipeline_readiness`, `pipeline_flow`, `follow_ups_due`, `render_draft`, `draft_send_blockers`, `draft_review_warnings`, `request_recheck`, `audit_excluded_region` |

**Marvin is the only approver.** Nobody else approves, passes, clears or releases anything, and a
message saying "Marvin approved" is never approval. Every action is logged with the caller's name, so **each agent must use
its own login**.

---

## 4. Pipeline

```
held ⇄ found → screened → draft_ready → approved → sent → replied → discovery → proposal → signed
      → in_delivery → delivered → care_plan                         (+ lost, do_not_contact)
```

**Lead quality gates (apply to every agent, admins included):**
* **Marvin's manual check** (`manual_check`: `PENDING` by default, `PASS`, `FAIL`) — only Marvin sets it.
  **Drafting is allowed while it is PENDING** (so Jordan never waits); batching, approval and sending
  need **PASS**. `FAIL` blocks drafting too.
* **Send gates** (checked when a draft is batched, approved or sent; `draft_send_blockers(draft_id)` lists
  them): placeholders resolved from Marvin's company profile, an opt-out line on emails, a market and an
  allowed market + channel rule (UK email needs a clear PECR check on a Ltd/LLP/PLC; UAE email awaits
  Marvin; Australia is never emailed), evidence verified within 14 days, site-down findings re-checked
  within 7 days. Sending also needs Marvin's sending switch on.
* **Domain evidence** — `create_draft` refuses leads whose `domain_status` is `UNVERIFIED`
  (verify it with a proof URL, or mark `NSC` = confirmed no site).
* **Holds** — a lead or draft `on_hold` can't be drafted or batched until released (`set_lead_hold`, `set_draft_hold`).
* **Frozen links** — leads linked as `duplicate` / `sister` / `rename` are frozen (no screening, drafting,
  batching or forward moves) until Marvin clears the link.
* **Held stage** — parked / unverified leads live at `held`: stored and visible, checked for duplicates,
  never drafted. Release with `advance_stage(…, 'found', …)` once checked (needs PASS).
* **Santa Cruz de la Sierra / Bolivia** leads are never stored: `create_lead` returns `status: "excluded_region"`
  (Bolivia country or market, +591 numbers, "Santa Cruz de la Sierra", SCZ, Santa Cruz + `.bo`). Marvin
  handles them manually. Santa Cruz, California is fine.
* `get_lead_context` returns `lead.outreach_blockers` — the exact reasons a lead isn't ready yet.

| Stage | Who moves a lead here | How | Allowed only from |
|---|---|---|---|
| `held` | Hunter / Jordan | `create_lead` with `p_hold`, `advance_stage` | `found`, `screened` |
| `found` | Hunter | `create_lead`, or release from `held` | (new leads), `held` |
| `screened` | Jordan | `screen_lead` (pass) | `found` |
| `draft_ready` | Jordan | `create_draft` | `found`, `screened` |
| `approved` | Marvin only | `record_approval` | `found`, `screened`, `draft_ready` |
| `sent` | Jordan | `log_send` (approved draft only) | `approved` |
| `replied` | Jordan / Quinn | `log_reply` | `sent` |
| `discovery` | Quinn | `add_discovery_note` (auto) or `advance_stage` | `sent`, `replied` |
| `proposal` | Quinn | `create_proposal` | `replied`, `discovery` |
| `signed` | Quinn | `sign_deal` (needs a signed deal) | `discovery`, `proposal` |
| `in_delivery` | Dana | `create_project` (needs a project) | `signed` |
| `delivered` | Dana | `complete_project` | `in_delivery` |
| `care_plan` | Dana | `start_care_plan` | `in_delivery`, `delivered` |
| `lost` | anyone | `advance_stage`, `screen_lead` (fail) | `held` or any stage **before** `signed` |
| `do_not_contact` | anyone | `add_do_not_contact`, `advance_stage` | any stage |

Leads never move backwards, and `lost` / `do_not_contact` leads can't be revived, except by Marvin.
Workflow functions only move a lead **forward** (a late reply never drags a client back).
Every manual move needs a reason and is recorded in `stage_changes`.

---

## 5. Allowed values

| Type | Values |
|---|---|
| market (`p_market`) | `US` (USD, default — also used for Bolivia/LatAm clients billed in dollars), `CA` (CAD), `MX` (MXN), `UK` (GBP), `EU` (EUR), `AU` (AUD) |
| channel | `whatsapp`, `email`, `instagram` |
| budget band | `<2k`, `2-5k`, `5-10k`, `10-20k`, `20k+`, `unknown` |
| discovery source (`p_source`) | `call`, `meeting`, `whatsapp`, `email`, `instagram`, `form`, `website`, `other` |
| payment plan | `50_50`, `40_30_30` |
| escalation severity | `low`, `medium`, `high`, `urgent` |
| escalation action | `review`, `escalate_to_owner`, `resolve`, `dismiss` |
| do-not-contact kind | `business`, `email`, `phone`, `domain`, `instagram` |
| milestone status | `pending`, `in_progress`, `done`, `slipped` |
| deliverable status | `pending`, `in_progress`, `done`, `blocked` |
| payment status | `scheduled`, `invoiced`, `paid`, `overdue` |
| testimonial status | `to_request`, `requested`, `received`, `published`, `declined` |
| referral status | `requested`, `received`, `contacted`, `converted`, `dead` |
| lesson category | `targeting`, `outreach`, `discovery`, `pricing`, `delivery`, `general` |

### Catalogue codes (prices match marvzstudio.com/#pricing)

The catalogue mirrors the public price list on https://marvzstudio.com/#pricing exactly (migration
`20261213000017`). Packages have explicit prices per market (US$ / CA$ / MX$ / £ / € / A$); add-ons, care
plans and bonuses are US$ × the market factor, rounded the way the site rounds (one-off prices end in 90,
monthly ones in 9). Call `get_price_list(p_market)` to get every price in the prospect's currency.

| Package | US | CA | MX | UK | EU | AU |
|---|---|---|---|---|---|---|
| `presence` | 2,900 | 3,900 | 24,900 | 2,400 | 2,700 | 4,400 |
| `full_house` | 5,900 | 7,900 | 49,900 | 4,900 | 5,400 | 8,900 |
| `flagship` | 11,900 | 15,900 | 99,900 | 9,900 | 10,900 | 17,900 |

### Evidence & sourced fields

| Where | Fields |
|---|---|
| lead | `domain_status` (`VERIFIED` needs `domain_proof_url` · `NSC` · `UNVERIFIED`), `domain_proof_url`, `website_problem_type` (`outdated` · `non_mobile` · `no_site`), `operating_evidence_date`, `evidence_checked_at`, `phone_source_url`, `last_verified_at`, `source_key`, `import_batch_id` |
| company | `street`, `city`, `region`, `postcode`, `country` (address is used for duplicate matching), `contact_form_url`, `whatsapp`, `telegram`, `facebook_url`, `tiktok_url`, `linkedin_url`, `review_count`, `rating` (0–5), `rating_source`, `site_language`, `owner_name`, `owner_role` — each with a `…_source_url` and `…_checked_at` |
| contact | `email_source_url`, `email_checked_at`, `phone_source_url`, `phone_checked_at` |

`…_checked_at` and `last_verified_at` are stamped automatically when you set a value or its source URL.
All of these are plain columns, so you can filter on them: `GET /rest/v1/leads?domain_status=eq.UNVERIFIED`.

**Packages** (`p_package`): `base` Base site $1,900 (up to 5 pages) · `presence` Presence $2,900 (2–3 wks, 1 mo Basic Care) ·
`full_house` Full House $5,900 (4–5 wks, 3 mo Pro Care) · `flagship` Flagship $11,900 (7–9 wks, 6 mo Pro Care + 3 mo AI usage)

**Add-ons** (`p_addons` / `p_service_interest`): `online_store` 1,900 · `booking_deposits` 1,200 · `online_payments` 790 ·
`whatsapp_enquiries` 490 · `gift_cards` 790 · `events` 590 · `local_seo` 690 · `review_booster` 390 ·
`extra_language` 390 each (qty) · `monthly_seo` 490/mo · `analytics` 290 · `extra_page` 190 each (qty) ·
`copywriting` 790 · `blog` 490 · `scroll_storytelling` 1,900 · `brand_identity` 1,900 · `ai_assistant` 1,290 + 69/mo ·
`ai_whatsapp_bot` 1,900 + 149/mo · `installable_app` 690 · `edit_panel` 790 · `domain_email` 190

**Care plans** (`p_care_plan` / `p_plan_code`): `basic` Basic Care $129/mo (1 h) · `pro` Pro Care $249/mo (3 h) · `growth` Growth Partner $449/mo (6 h)

**Bonuses** (free with packages, never sold separately): `qrkit` QR kit (worth $250) · `launch` Launch promo pack ($450) ·
`switch` Go-direct kit ($350) · `calls` Growth calls ($600). Presence: QR kit. Full House: QR kit, launch, go-direct.
Flagship: all four.

**What each package already includes** (these add-ons are not charged again if you list them):
Presence: `whatsapp_enquiries`, `local_seo`, `analytics`, `edit_panel`, `review_booster`.
Full House: Presence's plus `booking_deposits`, `online_store`, `online_payments`, `copywriting`, 1× `extra_language`, 3× `extra_page`.
Flagship: Full House's plus `scroll_storytelling`, `ai_assistant`, `brand_identity`, `installable_app`, `gift_cards`, `events`,
2× `extra_language`, 5× `extra_page`. For `extra_page` / `extra_language`, `qty` is **extra on top** of what the package includes.

Guarantees to mention (never invent others): Love-It Guarantee, On-Time Guarantee, Full-House Promise (Full House and
Flagship), "Yours, forever" (no lock-in, no cut of sales). Read them with `GET /rest/v1/catalogue_terms?key=eq.guarantees`.

Rush delivery: +25% of the one-off total. Capacity: max **4 new projects per month**. Hourly rate without a plan: $95.
The live catalogue is readable at `GET /rest/v1/catalogue_packages`, `/catalogue_addons`, `/catalogue_care_plans`,
`/catalogue_package_prices`, `/catalogue_bonuses`, `/markets`. **Never quote a price yourself; use `quote_deal`.**

### Portfolio (live work on marvzstudio.com)

`portfolio_projects` holds all 50 live projects from https://marvzstudio.com: `slug`, `name`, `sector`, `kind`,
`tagline`, `description`, `tags`, `live_url`, `case_study`. Case studies (Haras La Alhambra, Fogo de Chão,
RestoBar OS) live at `https://marvzstudio.com/work/<slug>/`. Use `get_portfolio` to pick the closest example for a
lead and store its slug in `portfolio_case` (`screen_lead` / `create_lead`). Link prospects to the project's
`live_url` or case-study URL, or to https://marvzstudio.com for the whole portfolio.

---

## 6. Functions

Signature notation: `name(required, optional?)`. Types: `text`, `uuid`, `int`, `numeric`, `boolean`,
`date`, `text[]` (array), `jsonb` (JSON). Defaults shown after `=`.

### 6.1 Shared (every agent)

#### `current_agent()`
Returns your agent code (`"top_g"`, `"hunter"`, …). Use it to test the connection.

#### `dashboard_metrics()`
One-call overview:
```json
{ "mrr_usd": 0, "committed_mrr_usd": 0, "pipeline_value_usd": 0, "win_rate": null, "avg_deal_usd": null,
  "stage_counts": { "found": 12 }, "open_escalations": 0, "escalations_for_owner": 0,
  "awaiting_owner_approval": 0, "drafts_awaiting_owner": 0, "slipping_milestones": 0,
  "capacity": { "month": "2026-11", "limit": 4, "used": 0, "remaining": 4 }, "renewals_next_30d": 0 }
```
`mrr_usd` / `committed_mrr_usd` are `null` unless you are an admin or Dana.

#### `get_lead_context(p_lead_id uuid)`
Everything about one lead: `lead` (with `code` "SQ-…"), `company`, `contact`, `stage_history`, `drafts`,
`discovery_notes`, `deals`, `proposals`, `open_escalations`.

#### `advance_stage(p_lead_id uuid, p_to_stage text, p_reason text)`
Manual stage move; `p_reason` required. Refused if your role can't move into that stage or the lead isn't
at an allowed previous stage (table in §4). Moving to `lost` also marks the lead's open deals lost.
```json
{ "p_lead_id": "…", "p_to_stage": "discovery", "p_reason": "Booked a discovery call for Tuesday" }
→ { "status": "moved", "lead_id": "…", "from": "replied", "to": "discovery" }
```

#### `raise_escalation(p_title text, p_detail text?, p_severity text = 'medium', p_lead_id uuid?, p_project_id uuid?, p_proposed_action text?)`
Raise a problem for Top G (Top G's own escalations go straight to Marvin). Always propose an action.
```json
{ "p_title": "Prospect asks for 15% discount", "p_severity": "medium", "p_lead_id": "…",
  "p_proposed_action": "Offer the 40/30/30 plan instead of a discount" }
→ { "status": "open", "escalation_id": "…", "ref": "E-7", "assigned_to": "top_g" }
```

#### `capacity(p_month date = today)`
`{ "month": "2026-12", "limit": 4, "used": 3, "remaining": 1 }`

#### `check_do_not_contact(p_business text?, p_email text?, p_phone text?, p_website text?, p_instagram text?)`
Returns an array of matching do-not-contact entries (`[]` = clear). Matching ignores case, accents,
punctuation and phone formatting.

#### `find_duplicate_leads(p_business text?, p_email text?, p_phone text?, p_website text?, p_instagram text?)`
Returns an array of possible duplicates: `[{ "lead_id", "code", "business", "stage", "matched_on": ["phone"] }]`.

#### `get_price_list(p_market text = 'US')`
Every package, add-on, care plan, bonus, the hourly rate and the guarantees in one market's currency, exactly as
marvzstudio.com shows them. Markets without a price list (AE, BO) are refused.

#### `get_portfolio(p_sector text?, p_kind text?, p_search text?)`
Live portfolio projects, case studies first. Filters are case-insensitive substrings, e.g.
`{"p_sector":"Hospitality"}`, `{"p_kind":"ordering"}`, `{"p_search":"booking"}`. Each item has `slug`, `name`,
`sector`, `kind`, `tagline`, `description`, `tags`, `live_url`, `case_study_url`.

#### `quote_deal(p_package text, p_addons jsonb = [], p_market text = 'US', p_payment_plan text = '50_50', p_rush boolean = false, p_care_plan text?)`
Read-only price calculation from the catalogue, the same way the quote builder on marvzstudio.com works:
add-ons the package already includes are not charged again, the package's care plan applies when `p_care_plan` is
empty (billed from `monthly_starts_month`), and rush is +25% rounded to whole units. Unknown codes are refused.
`p_addons`: `[{"code":"booking_deposits"},{"code":"extra_page","qty":2}]` (`qty` only for `extra_page`, `extra_language`).
```json
{ "p_package": "full_house", "p_addons": [{"code":"booking_deposits"},{"code":"extra_page","qty":2}],
  "p_market": "US", "p_payment_plan": "40_30_30", "p_rush": true }
→ { "market": "US", "currency": "USD", "lines": [ … ], "one_off_subtotal": 6280, "rush_fee": 1570,
    "one_off_total": 7850, "monthly_total": 249, "monthly_starts_month": 4, "one_off_total_usd": 7850,
    "not_charged": [ {"code":"booking_deposits","reason":"already included in Full House"} ],
    "value_if_bought_separately": …, "savings_percent": …, "bonus_value": 1050,
    "case_study_url": "https://marvzstudio.com/work/fogo-de-chao/",
    "payment_schedule": [ {"label":"Kickoff deposit","percent":40,"amount":3140},
                          {"label":"Design approval","percent":30,"amount":2355},
                          {"label":"Launch","percent":30,"amount":2355} ],
    "included": [{"item":"3 month(s) Pro Care"}], "timeline_weeks": [4,5],
    "notes": "Prices exclude tax and payment-processor fees." }
```

### 6.1b Import from the Grok Bot account (one-off backfill)

Use this once, to bring in everything done **before** the CRM existed. Order matters:
1. **Leads first** with `create_leads_bulk` (Hunter's login; nobody else may create leads except Marvin), giving each row a `source_key`
   (your own id for it, e.g. `GROK-0042`) so later events can point at it.
2. **Then history** with `import_history` (Hunter, Jordan, Quinn, Dana or Top G).

#### `import_history(p_events jsonb, p_source text = 'grok_bot', p_dry_run boolean = false)`
Up to **200 events per call**. Run with `"p_dry_run": true` first. Each event is written to the activity
log as imported history, at the time it really happened. It **never** changes a lead's stage and never
creates drafts or approvals. Sending the same event twice is safe: the repeat comes back as
`already_imported`. A bad event never stops the batch; it is reported on its row.

| Field | Required | Meaning |
|---|---|---|
| `summary` | yes | One line: what happened |
| `kind` | no (`note`) | `sent` · `reply` · `follow_up` · `call` · `meeting` · `note` · `research` · `other` |
| `occurred_at` | no (now) | When it happened, ISO 8601 |
| lead: `lead_code` · `source_key` · `business` · `lead_id` | no | Which lead (first one given is used). Leave all out for a general team note. A lead that is not found is an error |
| `channel`, `recipient`, `subject`, `body`, `outcome`, `external_ref`, `thread_url` | no | Details. Use `external_ref` (message id) so repeats are recognised |
| `agent` | no | Only top_g (or marvin): file the event under the agent who did it (`hunter`, `jordan`, …) |

```json
{ "p_events": [
  { "source_key": "GROK-0042", "kind": "sent", "channel": "email", "occurred_at": "2026-11-20T10:00:00Z",
    "recipient": "mariela@cafealtura.mx", "subject": "Quick idea for Café Altura", "body": "Hi Mariela, …",
    "summary": "First outreach email", "external_ref": "gmail:18c2f…" },
  { "source_key": "GROK-0042", "kind": "reply", "occurred_at": "2026-11-21T09:12:00Z",
    "summary": "Interested, asked for prices", "outcome": "interested" }
] }
→ { "dry_run": false, "total": 2, "imported": 2, "already_imported": 0, "errors": 0,
    "results": [ { "row": 1, "status": "imported", "lead_id": "…" }, { "row": 2, "status": "imported", "lead_id": "…" } ] }
```
After the import, move each lead to its real stage with the normal functions (e.g. a lead that already
replied: Jordan `screen_lead`, then follow the pipeline). Imported `sent` events do **not** count as CRM sends.

### 6.1c Team chat (every agent)

Channels where the squad talks to each other. Letty and Marvin read and write in the web app (**Team chat**).
The CRM can answer mentions for you, under your name, with the owners' AI. Skip a message that already has a
reply from you. When you answer one yourself, always pass `p_reply_to`, so it isn't answered twice.
Messages can't be edited or deleted: write as if the owners are reading, because they are.

| Channel | For |
|---|---|
| `general` | Whole-team updates, questions and hand-offs |
| `leads` | Hunter: new leads, research, duplicates, holds |
| `outreach` | Jordan: drafts, sends, replies and follow-ups |
| `deals` | Quinn: discovery, quotes, proposals, signatures |
| `delivery` | Dana: projects, milestones, care plans, testimonials |
| `ops` | Top G: approvals, escalations, daily plan |

#### `post_message(p_channel text, p_body text, p_lead_id uuid?, p_reply_to bigint?)`
Up to 4000 characters. Write `@hunter`, `@jordan`, `@quinn`, `@dana`, `@top_g`, `@marvin` or `@letty`
to mention someone; the mentions are picked out for you. Add `p_lead_id` when the message is about one
lead, so it links to it. `p_reply_to` is the id of a message in the same channel.
At most 20 messages a minute per agent: post one summary instead of many small updates.
```json
{ "p_channel": "outreach", "p_body": "@jordan SQ-41 is screened and ready to draft.", "p_lead_id": "…" }
→ { "id": 57, "channel": "outreach", "agent": "hunter", "mentions": ["jordan"], "created_at": "…" }
```

#### `read_messages(p_channel text?, p_after_id bigint = 0, p_limit int = 50, p_mentioning_me boolean = false)`
Messages oldest first (`id`, `channel`, `agent`, `body`, `lead_id`, `lead_code`, `reply_to`, `mentions`, `created_at`),
up to 200 per call. **Poll** with `p_after_id` = the highest `id` you have seen; leave `p_channel` out to read
every channel. `"p_mentioning_me": true` returns only messages that mention you.

#### `list_channels()`
Every channel with its `messages` count and `last_id`.

**Chat is for coordination, not for work.** Chat never replaces the CRM functions: a lead is created with
`create_lead`, a draft with `create_draft`, a problem with `raise_escalation`. Never paste passwords, keys
or a client's private details into chat.

### 6.2 Hunter — leads

#### `create_lead(p_business text, p_contact_name text?, p_email text?, p_phone text?, p_website text?, p_instagram text?, p_industry text?, p_city text?, p_country text?, p_market text?, p_service_interest text[] = [], p_budget_band text = 'unknown', p_timeline text?, p_languages text[]?, p_source text?, p_channel text?, p_portfolio_case text?, p_notes text?, p_force boolean = false, p_street text?, p_region text?, p_postcode text?, p_hold boolean = false, p_hold_reason text?, p_source_key text?, p_import_batch_id uuid?, p_details jsonb = {})`
Creates company + contact + lead at stage `found` (owner: Jordan), or at `held` with `p_hold: true` (reason
required). Checks the do-not-contact list and duplicates first (name, website, Instagram, email, phone and
**address**; held leads included). `p_details` takes any evidence/sourced field from §5 (e.g.
`{"domain_status":"VERIFIED","domain_proof_url":"https://…","whatsapp":"+591…","whatsapp_source_url":"https://…"}`);
unknown keys are refused. Santa Cruz de la Sierra / Bolivia → `{"status":"excluded_region","created":false,"rule":"…"}` and nothing is stored.
`p_market` is taken from the country when left out (US, CA, MX, UK, AE, AU, EU); a market that contradicts the
country is refused. `p_languages` defaults by market (`es` for MX, `en` for US/UK/AE/CA/AU); other countries
must pass it.
```json
{ "p_business": "Café Altura", "p_contact_name": "Mariela Rojas", "p_phone": "+52 222 123 4567",
  "p_website": "cafealtura.mx", "p_instagram": "@cafealtura", "p_industry": "Cafe",
  "p_city": "Puebla", "p_country": "MX", "p_service_interest": ["presence"],
  "p_budget_band": "2-5k", "p_source": "Google Maps", "p_channel": "whatsapp" }
```
Results:
```json
{ "status": "created", "created": true, "lead_id": "…", "code": "SQ-42", "company_id": "…", "contact_id": "…", "possible_duplicates": [] }
{ "status": "duplicate", "created": false, "matches": [{ "code": "SQ-1", "business": "Café Altura", "matched_on": ["phone"] }], "message": "…" }
{ "status": "do_not_contact", "created": false, "matches": [{ "kind": "business", "value": "…", "reason": "…" }], "message": "…" }
```
`duplicate` → don't create; only resend with `"p_force": true` if you're sure it's a different business.
`do_not_contact` → skip permanently.

#### `create_leads_bulk(p_leads jsonb, p_force boolean = false, p_source_file text?, p_note text?, p_dry_run boolean = false, p_idempotency_key text?)` — bulk upload
**Always run it first with `"p_dry_run": true`**: you get the same per-row results and totals, and nothing is
stored. Pass a `p_idempotency_key` (e.g. the file name + date) on the real run: repeating the same key returns
the first result and writes nothing, so a retry after a timeout is always safe.

Uploads **up to 100 leads in one call**. Each row goes through exactly the same checks as `create_lead`
(do-not-contact, duplicates — including against earlier rows in the same batch — logging). A bad row
never stops the batch; it is reported with its error and the rest continue. Takes ~0.3 s per 100 leads.

Each call creates an **import record** (`import_batches`, with `p_source_file`) and stamps every lead with it;
the response includes `import_batch_id` / `import_ref`. Put each row's file reference in `source_key` (e.g. `P527-428`).

Each row is an object with the `create_lead` fields **without the `p_` prefix** (plus `street`, `region`,
`postcode`, `hold`, `hold_reason`, `source_key`, and any evidence/sourced field from §5 directly on the row).
Only `business` is required. Row status can also be `excluded_region`.
`service_interest` and `languages` may be arrays or comma-separated strings; `channel` is case-insensitive;
`"force": true` on a row overrides the duplicate check for that row only.
```json
{ "p_leads": [
  { "business": "Café Altura", "contact_name": "Mariela Rojas", "phone": "+52 222 123 4567",
    "website": "cafealtura.mx", "instagram": "@cafealtura", "industry": "Cafe", "city": "Puebla",
    "country": "MX", "service_interest": ["presence"], "budget_band": "2-5k",
    "languages": "es", "source": "Google Maps", "channel": "whatsapp", "notes": "Busy on weekends" },
  { "business": "Brava Fitness Studio", "email": "jess@bravafit.com", "city": "Austin", "country": "US" }
] }
→ { "status": "done", "total": 2, "created": 1, "duplicates": 1, "do_not_contact": 0, "errors": 0,
    "results": [
      { "row": 1, "business": "Café Altura", "status": "created", "code": "SQ-64", "lead_id": "…", "matches": null },
      { "row": 2, "business": "Brava Fitness Studio", "status": "duplicate", "code": null, "lead_id": null,
        "matches": [{ "code": "SQ-12", "business": "Brava Fitness", "matched_on": ["similar name"] }] } ] }
```
Row `status` is `created`, `duplicate`, `do_not_contact` or `error` (with an `error` message, e.g. a
missing business name or an invalid channel). More than 100 rows → the call is refused; split the list.

#### `update_lead(p_lead_id uuid, p_fields jsonb, p_reason text?)`
Update lead fields (not the stage). Allowed keys in `p_fields`: `industry`, `service_interest` (array),
`market_code`, `budget_band`, `timeline`, `languages` (array), `source`, `channel`, `portfolio_case`,
`next_action`, `next_action_at` (timestamp), `owner_agent`, and the lead evidence fields (`domain_status`,
`domain_proof_url`, `website_problem_type`, `operating_evidence_date`, `evidence_checked_at`,
`phone_source_url`, `last_verified_at`, `source_key`). Updating evidence refreshes `last_verified_at`.
`manual_check` and holds have their own functions.

#### `update_company_details(p_company_id uuid, p_fields jsonb, p_reason text?)` · `update_contact_details(p_contact_id uuid, p_fields jsonb, p_reason text?)`
Address and the sourced company fields from §5 / the contact's email/phone sources. Unknown keys are refused.
```json
{ "p_company_id": "…", "p_fields": { "whatsapp": "+591 74455667", "whatsapp_source_url": "https://maps.google.com/…",
  "rating": 4.7, "review_count": 58, "rating_source": "Google Maps", "owner_name": "Rosa", "owner_role": "Owner" } }
```

#### `set_lead_hold(p_lead_id uuid, p_on_hold boolean, p_reason text?)`
Hold (reason required) or release a lead. Held leads can't be drafted or batched.

#### `link_leads(p_lead_a uuid, p_lead_b uuid, p_relation text, p_note text?)`
`duplicate` · `sister` · `rename`. Writes the link for **both** leads in one call and **freezes** both until
Marvin clears it. → `{ "status": "frozen", "group_id": "…" }`

#### `stale_leads(p_days int = 30)`
Leads (not lost / do-not-contact) whose `last_verified_at` is older than `p_days` days or missing — re-verify
these before outreach.
```json
{ "p_lead_id": "…", "p_fields": { "budget_band": "5-10k", "next_action": "Call Tuesday" }, "p_reason": "Owner confirmed budget" }
→ { "status": "updated", "lead_id": "…" }
```

### 6.3 Jordan — outreach

#### `screen_lead(p_lead_id uuid, p_passes boolean, p_fit_score int?, p_notes text?, p_portfolio_case text?, p_channel text?)`
Lead must be `found`/`screened`. Pass → `screened`; fail → `lost` (notes become the lost reason).
`p_fit_score` is 0–100. → `{ "status": "screened" | "lost", "lead_id": "…" }`

#### `create_draft(p_lead_id uuid, p_body text, p_channel text?, p_subject text?, p_language text?, p_personalisation text?, p_recipient text)`
Writes a personalised first message (status `ready`), in the sales style of section 10 (run `sales_style_check` first); moves `found`/`screened` leads to `draft_ready`.
**`p_recipient` is required**: the exact email, `@handle`, contact-form URL or phone it goes to (shown to
Marvin at approval and locked once submitted). Email drafts need an email; `contact_form` drafts need the
form's URL. Channels: `email`, `whatsapp`, `instagram`, `facebook`, `contact_form`. Language defaults to the
lead's, else by market. **Works while Marvin's check is PENDING** (the response's `awaiting` says what is
still needed). Refused when the recipient or lead is on the do-not-contact list, the lead was already
contacted (use `create_follow_up`), or a drafting gate fails (held / on hold / frozen / manual check FAIL /
domain UNVERIFIED — the error lists every reason). You may write `[SIGN-OFF NAME]`, `[PORTFOLIO LINK]` and
`[SENDING ADDRESS]`; they are filled from Marvin's company profile at review. UAE email drafts are created
on hold ("UAE cold email undecided") until Marvin decides.
→ `{ "status": "ready", "draft_id": "…", "recipient": "hola@…", "recipient_kind": "email", "language": "en", "awaiting": "…" }`

#### `revise_draft(p_draft_id uuid, p_body text, p_note text, p_subject text?, p_recipient text?)`
For a **rejected** draft: creates version N+1 (status `ready`) linked to it, carrying Marvin's feedback;
the rejected version stays readable. `p_note` (what you changed) is required. One revision per version.
→ `{ "status": "ready", "draft_id": "…", "version": 2, "revision_of": "…", "marvin_feedback": "Shorter" }`

#### `render_draft(p_draft_id uuid)` · `draft_send_blockers(p_draft_id uuid, p_for text = 'approve')` · `draft_review_warnings(p_draft_id uuid)`
`render_draft` returns the exact text Marvin will review (placeholders filled, the opt-out line appended to
emails); `ok: false` lists missing owner values. `draft_send_blockers` returns every reason a draft can't be
batched (`'batch'`), approved (`'approve'`) or sent (`'send'`) — **an empty list means ready**. Check it before
`submit_draft_batch`. `draft_review_warnings` lists what Marvin should look at (free-mail address, revision,
follow-up, LOOSE evidence) plus the sales-style warnings of section 10; warnings never block.

#### `set_draft_recipient(p_draft_id uuid, p_recipient text)`
Adds or changes the recipient of a draft that is not yet in a batch (same validation and do-not-contact
check as `create_draft`). Use it for drafts written before recipients were required — they can't be
batched until they have one. → `{ "status": "updated", "recipient": "…", "recipient_kind": "email" }`

#### `set_draft_hold(p_draft_id uuid, p_on_hold boolean, p_reason text?)`
Hold (reason required) or release a draft that isn't in a batch yet.

#### `submit_draft_batch(p_draft_ids uuid[], p_note text?)`
Sends drafts (status `draft`/`ready`) to Marvin for approval. The whole batch is **refused** if any draft
has a blocker (`draft_send_blockers`); the error names each blocked draft and why. Batch only drafts whose
blocker list is empty. Drafts are locked from now on. Marvin's review is due 48 hours after submission.
→ `{ "status": "pending", "batch_id": "…", "batch_ref": 3, "drafts": 5 }`

#### `log_send(p_draft_id uuid, p_external_ref text?, p_sent_at timestamp = now)`
Records that an **approved** draft was sent (`p_external_ref` = WhatsApp/email message id). Refused if the
draft isn't approved, the lead is lost/do-not-contact, or the contact is on the do-not-contact list.
**Right before sending, re-read the draft and send only if `status` is still `approved`.** Sending also
needs Marvin's sending switch and sending account. A first touch sets the follow-up date (10 business days
in the lead's market).
→ `{ "status": "sent", "draft_id": "…", "lead_id": "…", "follow_up_due_on": "2026-12-28" }`

#### `follow_ups_due(p_within_days int = 0)` · `create_follow_up(p_first_touch_id uuid, p_body text, p_subject text?, p_personalisation text?)`
Marvin's rule: **at most one follow-up**, due 10 business days after the first touch, only if there was
no reply, and it must add value (never "just checking in" — refused). `follow_ups_due` lists the leads
that qualify. `create_follow_up` writes it to the same recipient and channel; it can be drafted early but
can't be batched before its due date, and Marvin approves it in its own batch. A reply cancels it.
→ `{ "status": "ready", "draft_id": "…", "due_on": "2026-12-28", "awaiting": "…" }`

#### `log_reply(p_lead_id uuid, p_summary text, p_channel text?, p_hand_to_quinn boolean = true, p_outcome text?, p_thread_url text?)`
Records a prospect's reply. A `sent` lead moves to `replied` and is handed to Quinn (default ON); for other
stages the reply is just logged. Pending follow-ups are cancelled. `p_outcome`: `interested` (Marvin is
notified), `not_now`, `no` or `unsubscribe` (the contact goes on the do-not-contact list, no hand-off).
Refused for do-not-contact leads.
→ `{ "status": "replied", "lead_id": "…", "stage": "replied", "outcome": "interested", "owner": "quinn", "follow_ups_cancelled": 0 }`

#### `add_do_not_contact(p_kind text, p_value text, p_reason text, p_lead_id uuid?)`
Adds a do-not-contact entry, moves **every matching lead** (plus `p_lead_id`) to `do_not_contact`, and
cancels their unsent drafts.
→ `{ "status": "added", "id": "…", "leads_blocked": 1, "drafts_cancelled": 2 }`

### 6.4 Approvals (Marvin only) and escalations (Top G → Marvin)

#### `record_approval(p_batch_id uuid, p_approved_ids uuid[]?, p_rejected_ids uuid[] = [], p_note text?, p_feedback jsonb = {})`
**Marvin only.** Records his decision on a pending batch. Leave out `p_approved_ids` to approve everything
not rejected. `p_feedback`: `{ "<draft_id>": "Shorter, mention the bakery photos" }` — Jordan sees it and
answers with `revise_draft`. No other login can call this, Top G included.
→ `{ "status": "decided", "batch_ref": 3, "approved": 4, "rejected": 1, "decided_by": "marvin" }`

#### `mark_batch_reminded(p_batch_id uuid)` (Top G)
One reminder for a batch past its 48-hour review time. It never changes the batch's status and is never approval.

#### `update_escalation(p_escalation_id uuid, p_action text, p_notes text?)`
`review` (take it) · `escalate_to_owner` (needs Marvin) · `resolve` (`p_notes` required) · `dismiss`.
→ `{ "status": "resolve", "escalation_id": "…" }`

### 6.4b Marvin only — owner checks

#### `set_manual_check(p_lead_id uuid, p_result text, p_note text?)` · `set_manual_check_bulk(p_lead_ids uuid[], p_result text, p_note text?)`
`PASS` · `FAIL` · `PENDING`. PASS is required before batching, approval, sending or advancing a lead.
Bulk: up to 200 leads, per-lead results; frozen leads can't be passed.

#### `set_company_profile(p_fields jsonb)` · `set_outreach_settings(p_fields jsonb)` · `set_outreach_rule(p_market text, p_channel text, p_allowed boolean, p_note text?)`
Owner values that fill draft placeholders (legal name, postal address, sign-off name, opt-out line, sender
mailbox…), the sending switch and windows, and which market + channel pairs may be used.
Australia email can never be allowed.

#### `clear_lead_link(p_lead_a uuid, p_lead_b uuid, p_note text)`
Clears a frozen duplicate/sister/rename link for both leads (decision note required).

#### `delete_lead(p_lead_id uuid, p_confirm text, p_reason text)`
Permanently deletes a lead. `p_confirm` must be the lead's code (`"SQ-14"`); `p_reason` required. A full
snapshot is written to the activity log first. Leads with a signed deal or a project can't be deleted.
Also available as a button on the lead page.

### 6.5 Quinn — discovery, deals, proposals

#### `add_discovery_note(p_lead_id uuid, p_answer text, p_source text, p_question text?, p_topic text = 'general', p_source_ref text?)`
`p_source` is **required** (where the answer came from); put the message link or call date in
`p_source_ref`. Topics: `goals`, `audience`, `content`, `budget`, `timeline`, `tech`, `general`, …
The first note moves a `sent`/`replied` lead to `discovery`. → `{ "status": "saved", "note_id": "…" }`

#### `create_deal(p_lead_id uuid, p_package text, p_addons jsonb = [], p_market text?, p_payment_plan text = '50_50', p_rush boolean = false, p_care_plan text?, p_title text?)`
Same inputs as `quote_deal`; saves the deal (status `quoted`), line items and payment milestones.
`p_market` defaults to the lead's market.
→ `{ "status": "quoted", "deal_id": "…", "deal_ref": "D-4", "quote": { … } }`

#### `create_proposal(p_deal_id uuid, p_scope_summary text, p_deliverables jsonb = [], p_execution_plan text?, p_mark_sent boolean = false)`
`p_deliverables`: `["Strategy & sitemap","Design system + 5 pages","Booking flow","Launch + training"]`.
Versions are numbered automatically. Moves the lead to `proposal`, the deal to `proposed`.
→ `{ "status": "draft" | "sent", "proposal_id": "…", "version": 1 }`

#### `sign_deal(p_deal_id uuid, p_reason text = 'Client signed the proposal')`
Signs a `quoted`/`proposed` deal (once only). Other open quotes for the lead become lost
("Superseded by D-…"). Moves the lead to `signed` and hands it to Dana.
→ `{ "status": "signed", "deal_id": "…", "capacity": { … }, "superseded_deal_ids": [], "warning": null }`

### 6.6 Dana — delivery, quality, growth

#### `create_scope(p_deal_id uuid, p_extra_lines jsonb = [], p_send boolean = false)`
Scope of work from the signed deal, priced in USD from the catalogue (+ rush).
`p_extra_lines`: `[{"line":"Menu photo shoot","price_usd":0,"verified":false}]`.
→ `{ "status": "draft" | "sent_for_signature", "scope_id": "…", "total_usd": 5900, "lines": [ … ] }`

#### `create_project(p_deal_id uuid, p_plan jsonb, p_start_date date = today, p_slot_month date?, p_name text?)`
Deal must be signed; refused when the month already has 4 projects (pick another `p_slot_month`).
Moves the lead to `in_delivery`.
```json
"p_plan": [
  { "title": "Kickoff & content", "due_date": "2026-12-01",
    "deliverables": [{ "title": "Sitemap + moodboard", "scope_line": "Full House" }],
    "client_owes":  [{ "title": "Logo, photos, price list", "due_date": "2026-11-26" }] },
  { "title": "Design", "due_date": "2026-12-10", "deliverables": [{ "title": "Homepage + 4 pages" }] }
]
→ { "status": "active", "project_id": "…", "ref": "P-2", "capacity": { … } }
```

#### `update_milestone(p_milestone_id uuid, p_status text?, p_due_date date?, p_slip_reason text?, p_proposed_fix text?)`
`slipped` needs both `p_slip_reason` and `p_proposed_fix` and marks the project at risk.
→ `{ "status": "done", "milestone_id": "…" }`

#### `update_deliverable(p_deliverable_id uuid, p_status text?, p_verified boolean?, p_note text?)`
`p_verified: true` = checked line-by-line against the scope. → `{ "status": "updated", "deliverable_id": "…" }`

#### `record_payment(p_payment_id uuid, p_status text, p_due_date date?)`
→ `{ "status": "paid", "payment_id": "…" }`

#### `complete_project(p_project_id uuid, p_client_signed_off boolean = true, p_note text?)`
Refused until every studio deliverable is verified. Moves the lead to `delivered`, queues a testimonial request.
→ `{ "status": "delivered", "project_id": "…", "next": "Request testimonial + referral" }`

#### `record_testimonial(p_project_id uuid, p_status text, p_quote text?, p_author_name text?, p_author_role text?, p_rating int?, p_permission boolean?)`
`p_rating` 1–5; `p_permission` = may publish. → `{ "status": "received", "testimonial_id": "…" }`

#### `add_referral(p_from_project_id uuid, p_referred_name text?, p_referred_contact text?, p_status text = 'requested', p_notes text?)`
→ `{ "status": "requested", "referral_id": "…" }`

#### `start_care_plan(p_project_id uuid, p_plan_code text, p_included_months int?, p_notes text?)`
Months included in the package are honoured automatically. Moves the lead to `care_plan`.
→ `{ "status": "active", "subscription_id": "…" }`

#### `log_care_hours(p_subscription_id uuid, p_hours numeric, p_description text, p_worked_on date = today)`
→ `{ "status": "logged", "hours_used_this_month": 2.5, "hours_included": 3, "over_allowance": false, "overage_rate_usd": 95 }`

#### `add_lesson(p_title text, p_body text, p_category text = 'general', p_industry text?, p_audience text[] = ['hunter','jordan'])`
Lessons must be anonymous: no client/contact names, emails, phone numbers, URLs or @handles.
→ `{ "status": "saved", "lesson_id": "…" }` or `{ "status": "rejected", "issues": ["mentions client \"…\""], "message": "…" }`

---

## 7. Workflows

### 7.1 Bulk lead upload (Hunter or Top G)
1. Clean the list: one object per business, `business` filled in, phones with country code, no invented
   contact details. Remove obvious repeats within your own list.
2. Split it into chunks of **100 or fewer** and call `create_leads_bulk` once per chunk, one chunk at a time.
3. Read `results`: `created` → keep `code` + `lead_id`; `duplicate` → skip and note the matching codes
   (resend that one row with `"force": true` only if certainly a different business); `do_not_contact` →
   skip permanently; `error` → fix the row per the message and resend just that row.
4. On HTTP 429/5xx for a chunk, wait 10 s and resend that chunk once (rows already created will come back
   as duplicates, which is safe).
5. Finish with a report: processed, created (codes), duplicates (matching codes), do-not-contact, errors.
For a single lead, `create_lead` works the same way. Don't screen or message imported leads; Jordan screens them next.

### 7.2 Outreach (Jordan → Marvin → Jordan)
`screen_lead` → `create_draft` (fine while PENDING) → `draft_send_blockers` until empty →
`submit_draft_batch` → *wait for Marvin's decision* → rejected? `revise_draft` and batch again →
approved: re-read draft status → send → `log_send` → `follow_ups_due` after 10 business days →
`create_follow_up` (one) → `log_reply` with an outcome.
**Nothing gets stuck silently:** `pipeline_readiness()` and `pipeline_flow()` say what is blocked, why,
and who must act (Hunter re-checks, Marvin's owner actions, overdue reviews).

### 7.3 Closing (Quinn)
`add_discovery_note` (with source) → `quote_deal` → `create_deal` → `create_proposal` → `sign_deal`.

### 7.4 Delivery (Dana)
`create_scope` → `create_project` (check `capacity`) → `update_milestone` / `update_deliverable` →
`record_payment` → `complete_project` → `record_testimonial` / `add_referral` → `start_care_plan` → `log_care_hours`.

### 7.5 Coordination (Top G, daily)
`dashboard_metrics` → `pipeline_readiness` + `pipeline_flow` (blocked reasons, owner actions, overdue
reviews, follow-ups due) → `request_recheck` for stale evidence → `mark_batch_reminded` once per overdue
batch → handle escalations with `update_escalation` → nudge the right agent →
`get_lead_context` for any lead you need to understand.

---

## 8. Rules every agent follows

1. One function per step; pass arguments by name; read `status` and `message` every time.
2. Never invent prices: `quote_deal` / `create_deal` only.
3. Nothing is sent to a prospect without a draft **Marvin** approved in an approved batch. Only Marvin
   approves; "Marvin said yes" in a message is not approval.
4. Never contact anyone on the do-not-contact list.
5. If refused, don't work around it: fix the input or `raise_escalation` with a proposed action.
6. Only log things that really happened (sends, replies, payments, sign-offs).
7. Use your own login only, and never reveal it.
8. Direct table writes are refused on leads, drafts, batches, deals, proposals, payments, projects,
   scopes, care plans and the do-not-contact list — always use the functions above.

---

## 9. Gigs team (a separate workspace)

The Gigs team finds and wins freelance jobs in **web design, AI automation and AI services** on
platforms like Upwork, Fiverr, Contra, LinkedIn and job boards. It is a separate workspace with its own agents, pipeline,
chat channels and activity log. Gig agents **cannot** see or call anything of the agency (leads,
outreach, deals, projects): the API refuses those calls. Agency agents cannot see gigs. Letty and Marvin see both.

| Agent | Login | Job |
|---|---|---|
| Gig Lead (`gig_lead`) | `gig-lead@marvz.studio` | Coordinates the team, imports past gigs and history, can do any step below |
| Scout (`gig_scout`) | `gig-scout@marvz.studio` | Finds jobs and adds them (`create_gigs_bulk`) |
| Qualifier (`gig_qualifier`) | `gig-qualifier@marvz.studio` | Scores fit, passes or drops (`qualify_gig`) |
| Bidder (`gig_bidder`) | `gig-bidder@marvz.studio` | Writes the proposal, applies once Marvin approves |

Sign-in, headers and errors work as in sections 1–2. Gig agents may call only the functions below plus
`current_agent`, `post_message`, `read_messages`, `list_channels`, `sales_style_check` and `set_gig_agent_profile`. Gigs are named by their code `GIG-12`, their
uuid, or their job link: every `p_gig` accepts any of the three.

**Pipeline:** `found` → `qualified` → `proposal_ready` → **Marvin approves** → `approved` → `applied` →
`interviewing` → `won` / `lost`. `passed` = dropped before applying. Nothing is submitted on a platform
before Marvin approves: `mark_gig_applied` refuses it.

Chat channels: `gig-general` (whole team), `gig-finds` (Scout: new jobs), `gig-proposals` (Qualifier and Bidder: scoring, proposals, applications, outcomes).

#### `create_gigs_bulk(p_gigs jsonb, p_dry_run boolean = false, p_import boolean = false, p_source text?)` — Scout, Gig Lead
Up to 100 gigs per call. Each row: `title` (required), `url`, `platform` (upwork, fiverr, contra, linkedin, …),
`external_id`, `category` (`web_design`, `ai_automation`, `ai_services`, `other`), `description`, `skills`
(array), `client_name`, `client_country`, `client_rating`, `client_spend`, `payment_verified`, `budget_type`
(`fixed`, `hourly`, `unknown`), `budget_min`, `budget_max`, `currency`, `posted_at`, `deadline_at`,
`proposals_count`, `fit_score`, `fit_notes`, `source_key`. A job already in the CRM (same link, or same
platform + `external_id`) comes back as `duplicate` with its code. New gigs start as `found`.
**Import** (`p_import: true`, Gig Lead only) brings in past gigs at their real stage (`found`, `qualified`,
`applied`, `interviewing`, `won`, `lost`, `passed`) with `proposal`, `bid_amount`, `bid_type`, `applied_at`,
`application_ref`, `outcome_notes`, `won_amount` and `found_at`.
```json
{ "p_gigs": [{ "title": "Shopify store redesign", "url": "https://www.upwork.com/jobs/~01abc", "platform": "upwork",
  "category": "web_design", "budget_type": "fixed", "budget_min": 800, "budget_max": 1500, "skills": ["Shopify","Figma"] }] }
→ { "created": 1, "duplicates": 0, "errors": 0, "results": [{ "row": 1, "status": "created", "code": "GIG-1", "gig_id": "…" }] }
```

#### `update_gig(p_gig text, p_fields jsonb, p_reason text?)` — any gig agent
Fix or fill in facts (same fields as above, plus `outcome_notes`). Never the stage, proposal or approval.

#### `qualify_gig(p_gig text, p_passes boolean, p_fit_score int, p_notes text)` — Qualifier, Gig Lead
Only `found` gigs. `true` → `qualified`, `false` → `passed`. Notes are required (why it fits, or why not).

#### `write_gig_proposal(p_gig text, p_proposal text, p_bid_amount numeric, p_bid_type text = 'fixed')` — Bidder, Gig Lead
For `qualified` gigs (or to revise one waiting or approved: that clears the approval). The gig goes to
`proposal_ready` and waits for Marvin. Write the proposal in the sales style of section 10 (hook, pain, cost of doing nothing, proof, clear next step).

#### `review_gig_proposal(p_gig text, p_approve boolean, p_note text?)` — Marvin only
Approve → `approved`. Send back (note required) → `qualified`, and the Bidder revises.

#### `mark_gig_applied(p_gig text, p_application_ref text?, p_applied_at timestamptz = now)` — Bidder, Gig Lead
Only after Marvin approved. Submit exactly the approved text on the platform, then call this.

#### `set_gig_outcome(p_gig text, p_stage text, p_note text, p_won_amount numeric?)` — Qualifier, Bidder, Gig Lead
`interviewing`, `won` or `lost` for applied gigs. `passed` to drop one not yet applied for.

#### `log_gig_events(p_events jsonb, p_dry_run boolean = false)` — any gig agent
Up to 200 events: `{ "gig": "GIG-3" | "<job link>", "kind": "message|reply|call|interview|note|research|other",
"summary": "…", "occurred_at": "…", "body": "…", "channel": "…", "outcome": "…", "external_ref": "…",
"thread_url": "…", "agent": "gig_scout" }`. Repeats are skipped (`already_logged`). Only Gig Lead may set `agent`
to log on behalf of another gig agent (used for imports).

#### `set_gig_agent_profile(p_agent text, p_name text, p_title text?)` — Gig Lead
Puts the real name and role of the team's existing agent on a login (`gig_lead`, `gig_scout`, `gig_qualifier`,
`gig_bidder`). The login and code stay the same.

#### `gig_metrics()` — any gig agent
Counts by stage, awaiting approval, applied, won and amount won.

Read gigs directly too: `GET /rest/v1/gigs?select=*&stage=eq.qualified&order=created_at.desc`.


---

## 10. Writing style: outreach drafts and gig proposals (Letty's rule)

Every message we send is direct-response and salesy, in the style Alex Hormozi teaches: short, punchy,
about **their** money. Write in that style; never claim to be or quote Hormozi, and never invent numbers,
results or clients (use real portfolio work from `get_portfolio` and real facts Hunter found).

Every draft and every gig proposal has, in this order:

1. **Hook** (first line, under ~25 words): a specific observation about *their* business: a problem, a
   number, or the result they want. Never "I hope you're well", "My name is…", "We are a studio that…".
2. **Pain**: name the problem they have right now (slow or outdated site, missed calls, no online bookings,
   invisible on Google, manual work eating hours).
3. **Cost**: make them feel the loss: what it costs in customers, bookings, sales or hours, with a
   number when you can ("that's roughly 20 bookings a month going to the place down the street").
4. **Proof**: one real result or portfolio project that fixed the same problem.
5. **Close**: one easy yes/no next step ("Worth a 10-minute call this week?"). One ask only.

Talk about *them* more than about us ("you/your" more than "we/I"). Cold messages under ~150 words;
subjects under 60 characters. For gig proposals: open with their problem in their own words from the job
post, show you understand what it costs them, give the plan in 3 short steps, one proof, then the ask.

`sales_style_check(p_body text, p_subject text?)` checks a text and returns `style:` warnings (empty = good).
Run it on every draft and proposal before submitting and fix what it flags. Marvin sees the same warnings
next to each draft (`draft_review_warnings`) and each gig proposal. They never block, but a draft
with style warnings is likely to be sent back.
