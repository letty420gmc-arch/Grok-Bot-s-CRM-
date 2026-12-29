export type Stage =
  | "held" | "found" | "screened" | "draft_ready" | "approved" | "sent" | "replied"
  | "discovery" | "proposal" | "signed" | "in_delivery" | "delivered" | "care_plan"
  | "lost" | "do_not_contact";

export type AgentCode = "letty" | "marvin" | "top_g" | "hunter" | "jordan" | "quinn" | "dana"
  | "gig_lead" | "gig_scout" | "gig_qualifier" | "gig_bidder";
/** Admins: full access (mirrors public.is_admin()). */
/** Marvin is the only admin and sole approver (migration 20261212000014). */
export const ADMINS: readonly string[] = ["marvin"];
export type Channel = "whatsapp" | "email" | "instagram" | "facebook" | "contact_form";

export interface Agent {
  code: AgentCode; name: string; kind: "human" | "ai"; title: string;
  description: string | null; color: string; active: boolean;
  /** owners (Letty, Marvin) · agency (the original squad) · gigs (the gigs team) */
  team?: "owners" | "agency" | "gigs";
}
export interface Market { code: string; name: string; currency: string; symbol: string; factor: number; sort: number }
export interface Package {
  code: string; name: string; price_usd: number; weeks_min: number | null; weeks_max: number | null;
  included_care_plan: string | null; included_care_months: number; ai_usage_months: number;
  description: string | null; includes: string[]; sort: number; active: boolean;
  // marvzstudio.com offer (migration 20261213000017)
  tagline?: string | null; best_for?: string | null; items?: Record<string, number>; bonuses?: string[];
  payment_plan?: "50_50" | "40_30_30"; featured?: boolean; promise?: boolean; case_slug?: string | null; site_id?: string | null;
}
export interface PackagePrice { package_code: string; market_code: string; price: number }
export interface Addon {
  code: string; name: string; price_usd: number; monthly_usd: number; per_unit: boolean;
  unit_label: string | null; description: string | null; sort: number; active: boolean;
  site_id?: string | null; category?: string | null; popular?: boolean;
}
export interface Bonus { code: string; name: string; description: string | null; value_usd: number; sort: number }
export interface PortfolioProject {
  slug: string; name: string; sector: string | null; kind: string | null; tagline: string | null; description: string | null;
  languages: string | null; tags: string[]; live_url: string | null; case_study: boolean; sort: number; active: boolean;
}
export interface CarePlan { code: string; name: string; monthly_usd: number; hours_included: number; description: string | null; sort: number; host_agent?: string | null }
/** An answer an agent still has to write, or could not. */
export interface ChatReply { message_id: number; agent_code: string; status: "queued" | "running" | "error"; error: string | null; created_at: string }
export interface TeamChatStatus { on: boolean; owner?: string; label?: string; model?: string | null }
export interface Term { key: string; value: unknown; description: string | null }

export interface Company {
  id: string; name: string; website: string | null; instagram: string | null; industry: string | null;
  city: string | null; country: string | null; market_code: string | null; notes: string | null;
  created_by: string | null; created_at: string;
  // address (#2) and sourced contact/reputation fields (#11, #12) — optional in older demo data
  street?: string | null; region?: string | null; postcode?: string | null;
  contact_form_url?: string | null; contact_form_source_url?: string | null; contact_form_checked_at?: string | null;
  instagram_source_url?: string | null; instagram_checked_at?: string | null;
  facebook_url?: string | null; tiktok_url?: string | null; linkedin_url?: string | null;
  socials_source_url?: string | null; socials_checked_at?: string | null;
  whatsapp?: string | null; whatsapp_source_url?: string | null; whatsapp_checked_at?: string | null;
  telegram?: string | null; telegram_source_url?: string | null; telegram_checked_at?: string | null;
  review_count?: number | null; rating?: number | null; rating_source?: string | null; rating_source_url?: string | null; rating_checked_at?: string | null;
  site_language?: string | null; site_language_source_url?: string | null; site_language_checked_at?: string | null;
  owner_name?: string | null; owner_role?: string | null; owner_source_url?: string | null; owner_checked_at?: string | null;
}
export interface Contact {
  id: string; company_id: string; full_name: string; role: string | null; email: string | null;
  phone: string | null; languages: string[]; created_at: string;
  email_source_url?: string | null; email_checked_at?: string | null; phone_source_url?: string | null; phone_checked_at?: string | null;
}
export interface Lead {
  id: string; ref: number; company_id: string; contact_id: string | null; stage: Stage;
  industry: string | null; service_interest: string[]; market_code: string | null; budget_band: string | null;
  timeline: string | null; languages: string[]; source: string | null; channel: Channel | null;
  portfolio_case: string | null; fit_score: number | null; screen_notes: string | null;
  owner_agent: AgentCode | null; next_action: string | null; next_action_at: string | null;
  lost_reason: string | null; stage_changed_at: string; created_by: AgentCode | null; created_at: string; updated_at: string;
  // lead quality (#3 #5 #7 #8 #10)
  on_hold?: boolean; hold_reason?: string | null; held_at?: string | null; held_by?: AgentCode | null;
  manual_check?: ManualCheck; manual_check_note?: string | null; manual_check_by?: AgentCode | null; manual_check_at?: string | null;
  domain_status?: DomainStatus; domain_proof_url?: string | null; website_problem_type?: ProblemType | null;
  operating_evidence_date?: string | null; evidence_checked_at?: string | null; phone_source_url?: string | null;
  last_verified_at?: string | null; import_batch_id?: string | null; source_key?: string | null;
}
export type ManualCheck = "PASS" | "FAIL" | "PENDING";
export type DomainStatus = "VERIFIED" | "NSC" | "UNVERIFIED";
export type ProblemType = "outdated" | "non_mobile" | "no_site";
export interface LeadRelation {
  id: string; group_id: string; lead_a: string; lead_b: string; relation: "duplicate" | "sister" | "rename";
  status: "frozen" | "cleared"; note: string | null; created_by: AgentCode | null; created_at: string;
  cleared_by: AgentCode | null; cleared_at: string | null; cleared_note: string | null;
}
export interface ImportBatch {
  id: string; ref: number; source_file: string | null; note: string | null; rows_total: number;
  rows_created: number; rows_skipped: number; created_by: AgentCode | null; created_at: string;
}
export interface StageChange { id: number; lead_id: string; from_stage: Stage | null; to_stage: Stage; agent_code: AgentCode | null; reason: string | null; created_at: string }
export interface Batch { id: string; ref: number; status: "pending" | "approved" | "partially_approved" | "rejected"; submitted_by: AgentCode; submitted_at: string; decided_by: string | null; decided_at: string | null; note: string | null }
export interface Draft {
  id: string; lead_id: string; channel: Channel; language: string; subject: string | null; body: string;
  personalisation: string | null; status: "draft" | "ready" | "in_batch" | "approved" | "rejected" | "sent";
  batch_id: string | null; reviewer_note: string | null; created_by: AgentCode | null; approved_at: string | null;
  sent_at: string | null; external_ref: string | null; created_at: string;
  recipient?: string | null; recipient_kind?: "email" | "handle" | "form_url" | "phone" | null;
  on_hold?: boolean; hold_reason?: string | null;
}
export interface DiscoveryNote { id: string; lead_id: string; topic: string; question: string | null; answer: string; source: string; source_ref: string | null; recorded_by: AgentCode | null; created_at: string }
export interface Deal {
  id: string; ref: number; lead_id: string; title: string; package_code: string | null; market_code: string; currency: string;
  payment_plan: "50_50" | "40_30_30"; rush: boolean; care_plan_code: string | null; one_off_subtotal: number; rush_fee: number;
  one_off_total: number; monthly_total: number; one_off_total_usd: number; monthly_total_usd: number;
  status: "draft" | "quoted" | "proposed" | "signed" | "lost"; signed_at: string | null; lost_reason: string | null;
  created_by: AgentCode | null; created_at: string;
}
export interface DealItem { id: string; deal_id: string; kind: "package" | "addon" | "care_plan"; code: string; name: string; qty: number; unit_price: number; monthly_price: number; line_total: number }
export interface Proposal { id: string; deal_id: string; lead_id: string; version: number; scope_summary: string; deliverables: string[]; execution_plan: string | null; status: string; sent_at: string | null; created_by: AgentCode | null; created_at: string }
export interface Project {
  id: string; ref: number; deal_id: string | null; lead_id: string | null; company_id: string | null; name: string;
  status: "planning" | "active" | "at_risk" | "delivered" | "closed"; slot_month: string; start_date: string | null;
  target_date: string | null; delivered_at: string | null; signed_off_at: string | null; health_note: string | null; created_at: string;
}
export interface ScopeLine { line: string; code?: string; kind?: string; price_usd: number; monthly_usd?: number; verified: boolean; note?: string }
export interface Scope { id: string; deal_id: string; project_id: string | null; version: number; lines: ScopeLine[]; total: number; currency: string; status: string; sent_at: string | null; signed_at: string | null }
export interface Milestone { id: string; project_id: string; title: string; due_date: string; original_due: string | null; status: "pending" | "in_progress" | "done" | "slipped"; completed_at: string | null; slip_reason: string | null; proposed_fix: string | null; sort: number }
export interface Deliverable { id: string; project_id: string; milestone_id: string | null; title: string; owner: "studio" | "client"; due_date: string | null; status: "pending" | "in_progress" | "done" | "blocked"; scope_line: string | null; verified: boolean; verified_note: string | null }
export interface Payment { id: string; deal_id: string; project_id: string | null; label: string; percent: number; amount: number; currency: string; due_date: string | null; status: "scheduled" | "invoiced" | "paid" | "overdue"; paid_at: string | null }
export interface Escalation {
  id: string; ref: number; lead_id: string | null; project_id: string | null; raised_by: AgentCode; title: string;
  detail: string | null; proposed_action: string | null; severity: "low" | "medium" | "high" | "urgent";
  status: "open" | "in_review" | "with_marvin" | "resolved" | "dismissed"; assigned_to: AgentCode;
  top_g_notes: string | null; resolution_notes: string | null; resolved_by: AgentCode | null; resolved_at: string | null; created_at: string;
}
export interface Activity { id: number; team?: "agency" | "gigs"; agent_code: AgentCode | null; action: string; entity_type: string | null; entity_id: string | null; lead_id: string | null; summary: string; payload: Record<string, unknown>; created_at: string }
export interface Lesson { id: string; title: string; body: string; category: string; industry: string | null; audience: string[]; created_by: AgentCode | null; created_at: string }
export interface Testimonial { id: string; project_id: string | null; company_id: string | null; status: string; quote: string | null; author_name: string | null; author_role: string | null; rating: number | null; permission_to_publish: boolean; requested_at: string | null; received_at: string | null; created_at: string }
export interface Referral { id: string; from_company_id: string | null; from_project_id: string | null; referred_name: string | null; referred_contact: string | null; status: string; lead_id: string | null; notes: string | null; created_at: string }
export interface CareSubscription { id: string; company_id: string; project_id: string | null; plan_code: string; market_code: string; currency: string; monthly_price: number; monthly_usd: number; hours_included: number; included_until: string | null; start_date: string; renewal_date: string; status: "active" | "paused" | "cancelled"; notes: string | null }
export interface CareHours { id: string; subscription_id: string; worked_on: string; hours: number; description: string; logged_by: AgentCode | null }
export interface DoNotContact { id: string; kind: string; value: string; reason: string | null; lead_id: string | null; added_by: AgentCode | null; created_at: string }

export interface Tables {
  agents: Agent[]; markets: Market[]; catalogue_packages: Package[]; catalogue_package_prices: PackagePrice[];
  catalogue_addons: Addon[]; catalogue_care_plans: CarePlan[]; catalogue_terms: Term[];
  catalogue_bonuses: Bonus[]; portfolio_projects: PortfolioProject[];
  companies: Company[]; contacts: Contact[]; leads: Lead[]; stage_changes: StageChange[];
  approval_batches: Batch[]; outreach_drafts: Draft[]; discovery_notes: DiscoveryNote[];
  deals: Deal[]; deal_items: DealItem[]; proposals: Proposal[]; projects: Project[]; scopes: Scope[];
  milestones: Milestone[]; deliverables: Deliverable[]; payments: Payment[]; escalations: Escalation[];
  activity_log: Activity[]; lessons: Lesson[]; testimonials: Testimonial[]; referrals: Referral[];
  care_subscriptions: CareSubscription[]; care_hours_log: CareHours[]; do_not_contact: DoNotContact[];
  lead_relations: LeadRelation[]; import_batches: ImportBatch[];
}
export type TableName = keyof Tables;

export interface ChatChannel { code: string; name: string; description: string | null; sort: number; host_agent?: string | null }
/** An answer an agent still has to write, or could not. */
export interface ChatReply { message_id: number; agent_code: string; status: "queued" | "running" | "error"; error: string | null; created_at: string }
export interface TeamChatStatus { on: boolean; owner?: string; label?: string; model?: string | null }
export interface ChatMessage {
  id: number; channel_code: string; agent_code: AgentCode; body: string; lead_id: string | null;
  reply_to: number | null; mentions: AgentCode[]; created_at: string;
}

export type GigStage = "found" | "qualified" | "proposal_ready" | "approved" | "applied" | "interviewing" | "won" | "lost" | "passed";
export interface Gig {
  id: string; ref: number; title: string; platform: string; url: string | null; external_id: string | null;
  category: "web_design" | "ai_automation" | "ai_services" | "other"; description: string | null; skills: string[];
  client_name: string | null; client_country: string | null; client_rating: number | null; client_spend: number | null;
  payment_verified: boolean | null; budget_type: "fixed" | "hourly" | "unknown"; budget_min: number | null; budget_max: number | null;
  currency: string; posted_at: string | null; deadline_at: string | null; proposals_count: number | null;
  fit_score: number | null; fit_notes: string | null; stage: GigStage; stage_changed_at: string;
  proposal: string | null; bid_amount: number | null; bid_type: "fixed" | "hourly" | null; review_note: string | null;
  approved_by: string | null; approved_at: string | null; applied_at: string | null; application_ref: string | null;
  outcome_notes: string | null; won_amount: number | null; source_key: string | null; imported: boolean;
  created_by: string | null; created_at: string; updated_at: string;
}
