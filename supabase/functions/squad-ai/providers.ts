import Anthropic from "npm:@anthropic-ai/sdk@1.21.0";

export type Connection = { id: string; provider: string; model: string | null; base_url: string | null; key: string };
export type Turn = { q: string; a: string };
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

export async function ask(c: Connection, system: string, history: Turn[], user: string, signal: AbortSignal): Promise<Answer> {
  const turns = history.flatMap((h) => [{ role: "user" as const, content: h.q }, { role: "assistant" as const, content: h.a }]);
  if (c.provider === "anthropic") {
    try {
      const msg = await anthropic(c).beta.messages.stream({
        model: c.model || ANTHROPIC_DEFAULT,
        max_tokens: 16000,
        system,
        messages: [...turns, { role: "user", content: user }],
        // If a safety check declines the question, the server retries on that model's own fallback.
        betas: ["server-side-fallback-2026-07-01"],
        fallbacks: "default",
      }, { signal }).finalMessage();
      if (msg.stop_reason === "refusal") throw new ProviderError("Claude declined to answer this one. Try wording it differently.");
      const text = msg.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("\n").trim();
      return {
        text: msg.stop_reason === "max_tokens" ? `${text}\n\n(The answer was cut off at the length limit.)` : text,
        model: msg.model, output: msg.usage.output_tokens,
        input: msg.usage.input_tokens + (msg.usage.cache_read_input_tokens ?? 0) + (msg.usage.cache_creation_input_tokens ?? 0),
      };
    } catch (e) { throw anthropicError(e, c.key); }
  }
  if (!c.model) throw new ProviderError("Pick a model for this connection first (AI connections in the CRM).");
  const data = await call(c, "/chat/completions", signal, {
    model: c.model, stream: false,
    messages: [{ role: "system", content: system }, ...turns, { role: "user", content: user }],
  });
  const content = data.choices?.[0]?.message?.content;
  const text = typeof content === "string" ? content : Array.isArray(content) ? content.map((p: any) => p?.text ?? "").join("") : "";
  return {
    // some open models put their private reasoning in the answer
    text: text.replace(/^\s*<think>[\s\S]*?<\/think>/i, "").trim(),
    model: data.model ?? c.model, input: data.usage?.prompt_tokens ?? null, output: data.usage?.completion_tokens ?? null,
  };
}
