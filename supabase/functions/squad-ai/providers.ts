import Anthropic from "npm:@anthropic-ai/sdk@1.21.0";

export type Connection = { id: string; provider: string; model: string | null; base_url: string | null; key: string };
export type Turn = { q: string; a: string };
export type Tool = { name: string; description: string; parameters: Record<string, unknown> };
/** Tools to work with, and how to run one. Whatever `run` returns goes back to the AI; it never throws for a tool that merely failed. */
export type Work = { tools: Tool[]; run(name: string, args: Record<string, unknown>): Promise<unknown>; until: number };
export type Answer = { text: string; model: string; input: number | null; output: number | null };

/** Everyone except Anthropic speaks the same chat-completions format. */
const BASES: Record<string, string> = {
  openai: "https://api.openai.com/v1",
  google: "https://generativelanguage.googleapis.com/v1beta/openai",
  xai: "https://api.x.ai/v1",
  openrouter: "https://openrouter.ai/api/v1",
  groq: "https://api.groq.com/openai/v1",
  mistral: "https://api.mistral.ai/v1",
  deepseek: "https://api.deepseek.com/v1",
  nvidia: "https://integrate.api.nvidia.com/v1",
  together: "https://api.together.xyz/v1",
};
export const ANTHROPIC_DEFAULT = "claude-opus-5-6";

export class ProviderError extends Error {}

export function baseUrl(c: Pick<Connection, "provider" | "base_url">): string {
  if (c.provider !== "custom") {
    const b = BASES[c.provider];
    if (!b) throw new ProviderError(`Unknown provider "${c.provider}"`);
    return b;
  }
  let u: URL;
  try { u = new URL(c.base_url ?? ""); } catch { throw new ProviderError("That address is not valid"); }
  const h = u.hostname.toLowerCase();
  // Names only (no IP addresses), and none of the names that point inside a network.
  if (u.protocol !== "https:" || u.port || u.username || !/\.[a-z]{2,}$/.test(h) || /(^|\.)(localhost|local|internal|intranet|lan|home|corp|arpa)$/.test(h)) {
    throw new ProviderError("The address must be a public https:// address");
  }
  return u.href.replace(/\/+$/, "");
}

/** A provider's error in words an owner can act on. Never includes the key. */
export function explain(status: number, detail: string, key: string): string {
  const clean = detail.split(key).join("[key]").replace(/\s+/g, " ").trim().slice(0, 240);
  if (status === 401 || status === 403) return `The key was refused. Check it, or make a new one. ${clean}`.trim();
  if (status === 402 || /insufficient_quota|credit balance|billing/i.test(detail)) return `This account is out of credit. ${clean}`.trim();
  if (status === 404) return `The model was not found for this key. Pick another model. ${clean}`.trim();
  if (status === 429) return `The provider's rate limit was reached. Try again shortly. ${clean}`.trim();
  if (status >= 500) return "The provider is having problems right now. Try again shortly.";
  return clean || `The provider answered with error ${status}.`;
}

async function call(c: Connection, path: string, signal: AbortSignal, body?: unknown) {
  // redirect: "manual" so a key can never be forwarded to another address
  const res = await fetch(baseUrl(c) + path, {
    method: body ? "POST" : "GET", redirect: "manual", signal,
    headers: { authorization: `Bearer ${c.key}`, ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let data: any = null;
  try { data = JSON.parse(text); } catch { /* not JSON */ }
  if (!res.ok) {
    const e = Array.isArray(data) ? data[0]?.error : data?.error;
    throw new ProviderError(explain(res.status, String(e?.message ?? (typeof e === "string" ? e : data?.message ?? "")), c.key));
  }
  if (data === null) throw new ProviderError("The provider sent something that is not an AI answer. Check the address.");
  return data;
}

const anthropic = (c: Connection) => new Anthropic({ apiKey: c.key, maxRetries: 1, baseURL: Deno.env.get("ANTHROPIC_TEST_URL") });
const anthropicError = (e: unknown, key: string) =>
  e instanceof Anthropic.APIError && e.status ? new ProviderError(explain(e.status, (e.error as any)?.error?.message ?? e.message, key)) : e;

export async function listModels(c: Connection, signal: AbortSignal): Promise<string[]> {
  if (c.provider === "anthropic") {
    try {
      const out: string[] = [];
      for await (const m of anthropic(c).models.list({ limit: 100 }, { signal })) out.push(m.id);
      return out;
    } catch (e) { throw anthropicError(e, c.key); }
  }
  const data = await call(c, "/models", signal);
  const rows: { id?: string }[] = Array.isArray(data) ? data : data.data ?? [];
  return [...new Set(rows.map((m) => m.id).filter((x): x is string => !!x))]
    // leave out what clearly can't chat
    .filter((id) => !/embed|whisper|tts|dall-e|moderation|image|rerank|transcri|realtime|guard|sora|veo|imagen/i.test(id))
    .sort().slice(0, 500);
}

const STEPS = 20;
const RESULT_MAX = 14_000;
const CUT = "\n\n(The answer was cut off at the length limit.)";
const WRAP_UP = "Stop using tools now. Say in a few lines what was done, and what is still left to do.";

/** One tool call: broken arguments and failures go back to the AI as an error it can read. */
async function use(work: Work, name: string, args: unknown): Promise<{ text: string; bad: boolean }> {
  let out: any;
  try {
    const a = typeof args === "string" ? JSON.parse(args || "{}") : args ?? {};
    if (typeof a !== "object" || Array.isArray(a)) throw new SyntaxError();
    out = await work.run(name, a);
  } catch (e) {
    if (!(e instanceof SyntaxError)) throw e;
    out = { error: "The arguments were not a valid JSON object" };
  }
  const text = JSON.stringify(out ?? null);
  return { text: text.length > RESULT_MAX ? `${text.slice(0, RESULT_MAX)}… (cut off: ask for less)` : text, bad: !!out?.error };
}

export async function ask(c: Connection, system: string, history: Turn[], user: string, signal: AbortSignal, work?: Work): Promise<Answer> {
  const turns = history.flatMap((h) => [{ role: "user" as const, content: h.q }, { role: "assistant" as const, content: h.a }]);
  if (work && !work.tools.length) work = undefined;
  const over = (step: number) => !!work && (step >= STEPS || Date.now() > work.until);
  return c.provider === "anthropic" ? await claude(c, system, turns, user, signal, over, work) : await others(c, system, turns, user, signal, over, work);
}

type Over = (step: number) => boolean;
type Message = { role: "user" | "assistant"; content: string };

async function claude(c: Connection, system: string, turns: Message[], user: string, signal: AbortSignal, over: Over, work?: Work): Promise<Answer> {
  const messages: Anthropic.Beta.BetaMessageParam[] = [...turns, { role: "user", content: user }];
  let input = 0, output = 0;
  try {
    for (let step = 0; ; step++) {
      const last = over(step);
      const msg = await anthropic(c).beta.messages.stream({
        model: c.model || ANTHROPIC_DEFAULT,
        max_tokens: 16000,
        system,
        messages,
        // the tools stay in the request to the end, because the conversation refers to them
        ...(work ? { tools: work.tools.map((t) => ({ name: t.name, description: t.description, input_schema: t.parameters as Anthropic.Beta.BetaTool.InputSchema })),
          tool_choice: { type: last ? "none" as const : "auto" as const }, cache_control: { type: "ephemeral" as const } } : {}),
        // If a safety check declines the question, the server retries on that model's own fallback.
        betas: ["server-side-fallback-2026-07-01"],
        fallbacks: "default",
      }, { signal }).finalMessage();
      input += msg.usage.input_tokens + (msg.usage.cache_read_input_tokens ?? 0) + (msg.usage.cache_creation_input_tokens ?? 0);
      output += msg.usage.output_tokens;
      if (msg.stop_reason === "refusal") throw new ProviderError("Claude declined to answer this one. Try wording it differently.");
      if (msg.stop_reason === "tool_use" && work && !last) {
        // When another model took over mid-answer, only its own part counts: earlier thinking and calls are left out.
        const cut = msg.content.findLastIndex((b) => b.type === "fallback");
        const content = msg.content.filter((b, i) => i >= cut || b.type === "text" || b.type === "fallback");
        const results: Anthropic.Beta.BetaContentBlockParam[] = [];
        for (const b of content) if (b.type === "tool_use") {
          const r = await use(work, b.name, b.input);
          results.push({ type: "tool_result", tool_use_id: b.id, content: r.text, is_error: r.bad });
        }
        if (over(step + 1)) results.push({ type: "text", text: WRAP_UP });
        messages.push({ role: "assistant", content: content as Anthropic.Beta.BetaContentBlockParam[] }, { role: "user", content: results });
        continue;
      }
      const text = msg.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("\n").trim();
      return { text: msg.stop_reason === "max_tokens" ? `${text}${CUT}` : text, model: msg.model, input, output };
    }
  } catch (e) { throw anthropicError(e, c.key); }
}

async function others(c: Connection, system: string, turns: Message[], user: string, signal: AbortSignal, over: Over, work?: Work): Promise<Answer> {
  if (!c.model) throw new ProviderError("Pick a model for this connection first (AI connections in the CRM).");
  const messages: Record<string, unknown>[] = [{ role: "system", content: system }, ...turns, { role: "user", content: user }];
  let input: number | null = null, output: number | null = null;
  for (let step = 0; ; step++) {
    const last = over(step);
    let data: any;
    try {
      data = await call(c, "/chat/completions", signal, {
        model: c.model, stream: false, messages,
        ...(work ? { tools: work.tools.map((t) => ({ type: "function", function: t })), tool_choice: last ? "none" : "auto" } : {}),
      });
    } catch (e) {
      // Some models can only talk. They still answer, and are told that they can't act.
      if (!work || step || !(e instanceof ProviderError) || !/\b(tools?|function.?call\w*)\b/i.test(e.message)) throw e;
      work = undefined; step = -1;
      messages[0] = { role: "system", content: `${system}\n\nImportant: this AI model cannot use the tools, so you cannot change anything in the CRM right now. Say so when you are given a job, and suggest picking a model with tool use.` };
      continue;
    }
    if (data.usage) { input = (input ?? 0) + (data.usage.prompt_tokens ?? 0); output = (output ?? 0) + (data.usage.completion_tokens ?? 0); }
    const choice = data.choices?.[0], m = choice?.message;
    const calls = m?.tool_calls as { id: string; function: { name: string; arguments: string } }[] | undefined;
    if (calls?.length && work && !last) {
      // The calls go back exactly as they came (some providers sign them); reasoning too, where a provider asks for it.
      messages.push({ role: "assistant", content: m.content ?? "", tool_calls: calls, ...(m.reasoning_content ? { reasoning_content: m.reasoning_content } : {}) });
      const cutOff = choice.finish_reason === "length";
      for (const t of calls) messages.push({ role: "tool", tool_call_id: t.id, content: cutOff ? '{"error":"This call was cut off. Send less at once."}' : (await use(work, t.function.name, t.function.arguments)).text });
      if (over(step + 1)) messages.push({ role: "user", content: WRAP_UP });
      continue;
    }
    const content = m?.content;
    const text = typeof content === "string" ? content : Array.isArray(content) ? content.map((p: any) => p?.text ?? "").join("") : "";
    return {
      // some open models put their private reasoning in the answer
      text: text.replace(/^\s*<think>[\s\S]*?<\/think>/i, "").trim() + (choice?.finish_reason === "length" ? CUT : ""),
      model: data.model ?? c.model, input, output,
    };
  }
}
