import { TR, type Translate } from "@/i18n/core";
import type { Stage } from "./types";

export const STAGES: { key: Stage; label: string; tone: Tone; owner: string }[] = [
  { key: "held", label: "Held", tone: "amber", owner: "hunter" },
  { key: "found", label: "Found", tone: "slate", owner: "hunter" },
  { key: "screened", label: "Screened", tone: "slate", owner: "jordan" },
  { key: "draft_ready", label: "Draft ready", tone: "blue", owner: "jordan" },
  { key: "approved", label: "Approved", tone: "blue", owner: "marvin" },
  { key: "sent", label: "Sent", tone: "blue", owner: "jordan" },
  { key: "replied", label: "Replied", tone: "violet", owner: "jordan" },
  { key: "discovery", label: "Discovery", tone: "violet", owner: "quinn" },
  { key: "proposal", label: "Proposal", tone: "amber", owner: "quinn" },
  { key: "signed", label: "Signed", tone: "green", owner: "quinn" },
  { key: "in_delivery", label: "In delivery", tone: "green", owner: "dana" },
  { key: "delivered", label: "Delivered", tone: "green", owner: "dana" },
  { key: "care_plan", label: "Care plan", tone: "teal", owner: "dana" },
];
export const EXIT_STAGES: { key: Stage; label: string; tone: Tone }[] = [
  { key: "lost", label: "Lost", tone: "red" },
  { key: "do_not_contact", label: "Do not contact", tone: "red" },
];
export const ALL_STAGES = [...STAGES, ...EXIT_STAGES];
export const stageMeta = (s: Stage) => ALL_STAGES.find((x) => x.key === s) ?? { key: s, label: s, tone: "slate" as Tone };

export type Tone = "slate" | "blue" | "violet" | "amber" | "green" | "teal" | "red" | "accent";

export const BUDGET_BANDS = ["<2k", "2-5k", "5-10k", "10-20k", "20k+", "unknown"];
export const CHANNELS = ["whatsapp", "email", "instagram", "facebook", "contact_form"] as const;

/** Stages each agent may move a lead INTO (mirrors public.allowed_target_stages). */
export const ALLOWED_TARGETS: Record<string, Stage[] | "all"> = {
  // Marvin is the sole approver; Letty and Top G move no leads (migration 20261212000014)
  marvin: "all",
  hunter: ["held", "found", "lost", "do_not_contact"],
  jordan: ["held", "found", "screened", "draft_ready", "sent", "replied", "lost", "do_not_contact"],
  quinn: ["replied", "discovery", "proposal", "signed", "lost", "do_not_contact"],
  dana: ["signed", "in_delivery", "delivered", "care_plan", "lost", "do_not_contact"],
};

/**
 * Stages a lead may come FROM for each target (mirrors public.stage_predecessors,
 * migration 20261114000005). The database is the authority; this only lets the
 * UI hide moves that would be refused. A unit test keeps the two in sync.
 */
export const STAGE_PREDECESSORS: Record<Stage, Stage[]> = {
  held: ["found", "screened"],
  found: ["held"],
  screened: ["found"],
  draft_ready: ["found", "screened"],
  approved: ["found", "screened", "draft_ready"],
  sent: ["approved"],
  replied: ["sent"],
  discovery: ["sent", "replied"],
  proposal: ["replied", "discovery"],
  signed: ["discovery", "proposal"],
  in_delivery: ["signed"],
  delivered: ["in_delivery"],
  care_plan: ["in_delivery", "delivered"],
  lost: ["held", "found", "screened", "draft_ready", "approved", "sent", "replied", "discovery", "proposal"],
  do_not_contact: ["held", "found", "screened", "draft_ready", "approved", "sent", "replied", "discovery", "proposal",
    "signed", "in_delivery", "delivered", "care_plan", "lost"],
};

/** Which function should make this move instead of a manual stage change. */
const VIA_RPC: Partial<Record<Stage, string>> = {
  approved: "Marvin approves drafts on the Approvals page",
  sent: "Jordan logs the send with log_send",
  signed: "Quinn signs the deal with sign_deal",
  in_delivery: "Dana starts the project with create_project",
};

/** Can `agent` move a lead from `from` to `to`? Returns the reason when not. */
export function canMoveStage(agent: string, from: Stage, to: Stage, tr: Translate = TR.en): { ok: true } | { ok: false; reason: string } {
  if (from === to) return { ok: false, reason: tr("Current stage") };
  const targets = ALLOWED_TARGETS[agent];
  if (!targets) return { ok: false, reason: tr("Only Marvin and the agents move leads") };
  if (targets === "all") return { ok: true };
  if (!targets.includes(to)) return { ok: false, reason: tr("Not your stage") };
  if (!STAGE_PREDECESSORS[to].includes(from)) return { ok: false, reason: tr("Not from {0}", tr(stageMeta(from).label)) };
  if (VIA_RPC[to]) return { ok: false, reason: tr(VIA_RPC[to]!) };
  return { ok: true };
}

export const OPEN_DEAL_STATUSES = ["draft", "quoted", "proposed"] as const;

/** What the activity log calls each action. */
export const ACTION_LABEL: Record<string, string> = {
  create_lead: "created lead", screen_lead: "screened", create_draft: "drafted outreach",
  submit_draft_batch: "submitted batch", record_approval: "recorded approval", log_send: "sent outreach",
  log_reply: "logged reply", add_discovery_note: "discovery note", create_deal: "quoted deal",
  create_proposal: "proposal", sign_deal: "signed", stage_change: "stage change", raise_escalation: "escalated",
  update_escalation: "escalation", create_scope: "scope of work", create_project: "project kickoff",
  update_milestone: "milestone", update_deliverable: "deliverable", record_payment: "payment",
  complete_project: "delivered", record_testimonial: "testimonial", add_referral: "referral",
  start_care_plan: "care plan", log_care_hours: "care hours", add_lesson: "lesson",
  add_do_not_contact: "do not contact", create_lead_blocked: "blocked lead", update_lead: "updated lead",
  create_leads_bulk: "bulk import", set_manual_check: "manual check", link_leads: "linked leads",
  clear_lead_link: "cleared link", hold_lead: "held lead", release_lead: "released lead", delete_lead: "deleted lead",
  set_draft_recipient: "set recipient", hold_draft: "held draft", release_draft: "released draft",
  answer_prompt: "answer prompt", answer_chat: "answer chat", reset_login: "reset login",
};
