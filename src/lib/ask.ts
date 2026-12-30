import type { SupabaseClient } from "@supabase/supabase-js";

export type AiConnection = {
  id: string; kind: "api_key" | "plan"; provider: string; label: string; model: string | null; base_url: string | null;
  key_hint: string | null; is_default: boolean; team_chat: boolean; status: "untested" | "ok" | "error"; last_error: string | null;
  last_used_at: string | null; bridge_seen_at: string | null;
};
export type AgentPrompt = {
  id: string; agent_code: string; route: "ai" | "chat"; source: "crm" | "world"; prompt: string;
  status: "queued" | "running" | "done" | "error"; answer: string | null; error: string | null; model: string | null; created_at: string;
  actions?: AgentAction[];
};
/** What the agent did in the CRM while answering. */
export type AgentAction = { tool: string; writes: boolean; ok: boolean; about?: string; error?: string };
export type AskAgent = { code: string; name: string; title: string; color: string; kind: "ai" | "human"; team: "agency" | "gigs" };

/** `keys` is where an owner makes a key; `models` hints what to type when a provider can't list its models. */
export const PROVIDERS: { id: string; name: string; keys?: string; note?: string }[] = [
  { id: "anthropic", name: "Claude (Anthropic API)", keys: "https://platform.claude.com/settings/keys" },
  { id: "openai", name: "OpenAI (ChatGPT API)", keys: "https://platform.openai.com/api-keys" },
  { id: "google", name: "Google Gemini", keys: "https://aistudio.google.com/apikey" },
  { id: "xai", name: "xAI (Grok)", keys: "https://console.x.ai" },
  { id: "openrouter", name: "OpenRouter (many models)", keys: "https://openrouter.ai/keys" },
  { id: "groq", name: "Groq", keys: "https://console.groq.com/keys" },
  { id: "mistral", name: "Mistral", keys: "https://console.mistral.ai/api-keys" },
  { id: "deepseek", name: "DeepSeek", keys: "https://platform.deepseek.com/api_keys" },
  { id: "nvidia", name: "NVIDIA", keys: "https://build.nvidia.com" },
  { id: "together", name: "Together AI", keys: "https://api.together.ai/settings/api-keys" },
  { id: "custom", name: "Another provider (OpenAI-compatible)", note: "Any service that offers an OpenAI-compatible address, such as Perplexity or Fireworks." },
];
export const PLAN_NAMES: Record<string, string> = { claude_plan: "Claude plan", codex_plan: "ChatGPT plan (Codex)" };
export const providerName = (id: string) => PLAN_NAMES[id] ?? PROVIDERS.find((p) => p.id === id)?.name ?? id;

/** The plan bridge checks in every few seconds; two silent minutes means it is off. */
export const planOnline = (c: AiConnection, now = Date.now()) =>
  c.kind === "plan" && !!c.bridge_seen_at && now - new Date(c.bridge_seen_at).getTime() < 120_000;
export const usable = (c: AiConnection, now = Date.now()) => c.kind === "api_key" || planOnline(c, now);

export const CONNECTION_COLS = "id,kind,provider,label,model,base_url,key_hint,is_default,team_chat,status,last_error,last_used_at,bridge_seen_at";
const PROMPT_COLS = "id,agent_code,route,source,prompt,status,answer,error,model,created_at,actions";

export async function loadConnections(sb: SupabaseClient): Promise<AiConnection[]> {
  const { data, error } = await sb.from("ai_connections").select(CONNECTION_COLS).order("created_at");
  if (error) throw new Error(error.message);
  return data as unknown as AiConnection[];
}

export async function loadPrompts(sb: SupabaseClient, agent: string): Promise<AgentPrompt[]> {
  const { data, error } = await sb.from("agent_prompts").select(PROMPT_COLS).eq("agent_code", agent)
    .order("created_at", { ascending: false }).limit(40);
  if (error) throw new Error(error.message);
  return (data as unknown as AgentPrompt[]).reverse();
}

/** Calls an Edge Function and turns its error body into a plain Error. */
export async function callFunction<T>(sb: SupabaseClient, name: string, body: Record<string, unknown>): Promise<T> {
  const { data, error } = await sb.functions.invoke(name, { body });
  if (error) {
    const res = (error as { context?: Response }).context;
    const j = res && typeof res.json === "function" ? await res.json().catch(() => null) : null;
    throw new Error(j?.error ?? "Could not reach the server. Check your connection and try again.");
  }
  return data as T;
}

/** Sends a question. `via` is a connection id, or "chat" to post it to the bot itself in team chat. */
export async function askAgent(sb: SupabaseClient, agent: string, prompt: string, via: string, source: "crm" | "world"): Promise<AgentPrompt> {
  const { data, error } = await sb.rpc("ask_agent", {
    p_agent: agent, p_prompt: prompt, p_route: via === "chat" ? "chat" : "ai", p_connection: via === "chat" ? null : via, p_source: source,
  });
  if (error) throw new Error(error.message);
  const row = data as AgentPrompt & { kind: string | null };
  if (row.kind === "api_key") {
    // A failure to start is shown on the question itself; the row stays queued and expires.
    try { await callFunction(sb, "squad-ai", { action: "run", prompt: row.id }); }
    catch (e) { return { ...row, status: "error", error: (e as Error).message }; }
  }
  return row;
}

export const isWaiting = (p: AgentPrompt) =>
  (p.status === "queued" || p.status === "running") && Date.now() - new Date(p.created_at).getTime() < (p.route === "chat" ? 864e5 : 12 * 60_000);

export type Block = { code: boolean; text: string };
/** Splits an answer into text and ``` code ``` blocks. */
export function blocks(answer: string): Block[] {
  return answer.split(/^```[^\n]*\n?/m).map((text, i) => ({ code: i % 2 === 1, text: text.replace(/\n$/, "") })).filter((b) => b.text.trim());
}

export const ACTION_LABELS: Record<string, string> = {
  create_lead: "Added a lead",
  update_lead: "Updated a lead",
  set_lead_hold: "Changed a hold",
  screen_lead: "Screened a lead",
  create_draft: "Wrote a draft",
  revise_draft: "Rewrote a draft",
  create_follow_up: "Wrote a follow-up",
  submit_draft_batch: "Handed drafts to Marvin",
  add_discovery_note: "Saved a note",
  create_deal: "Made a quote",
  create_proposal: "Wrote a proposal",
  create_scope: "Wrote a scope of work",
  create_project: "Started a project",
  update_milestone: "Moved a milestone",
  add_lesson: "Saved a lesson",
  update_escalation: "Handled an escalation",
  request_recheck: "Asked for a recheck",
  raise_escalation: "Raised an escalation",
  create_gigs_bulk: "Added gigs",
  update_gig: "Updated a gig",
  qualify_gig: "Scored a gig",
  write_gig_proposal: "Wrote a gig proposal",
  post_message: "Posted in team chat",
};
const REFUSALS: Record<string, string> = { duplicate: "already in the CRM", do_not_contact: "on the do-not-contact list", excluded_region: "in a region we don't work in" };
export const refusal = (why = "") => REFUSALS[why] ?? why;

/** A first job for each agent, one it can really finish. */
export const FIRST_JOBS: Record<string, string> = {
  hunter: "Find 5 cafés in Austin, Texas without a website and add them as leads.",
  jordan: "Screen the new leads and write a first message for the ones that fit.",
  quinn: "Make a quote for the lead that is closest to buying.",
  dana: "Check every project and tell me what is late.",
  top_g: "Go through the pipeline, find what is stuck and flag it.",
  gig_scout: "Which open gigs are missing facts? Fill in what you can.",
  gig_qualifier: "Score every new gig and pass or drop it.",
  gig_bidder: "Write a proposal for the best qualified gig.",
  gig_lead: "Look at the open gigs and tell the team what to do today.",
};
