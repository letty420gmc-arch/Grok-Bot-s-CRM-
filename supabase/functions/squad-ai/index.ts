// Runs a question through an owner's own API key. The key is read from Supabase Vault here and never leaves
// the server. An agent that is given a job works in the CRM through agent_tool, which checks what that agent may do.
// POST { action: "run", prompt } | { action: "models" | "test", connection }.
import { admin, caller, CORS, json } from "../_shared/http.ts";
import { message } from "./errors.ts";
import { lookup, toolsFor } from "./lookup.ts";
import { ask, type Connection, listModels, type Tool, type Turn, type Work } from "./providers.ts";

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;
const LIMIT_MS = 140_000; // the free plan stops a function after 150 seconds
const WRAP_UP_MS = 95_000; // from here on the agent sums up instead of starting more work

async function run(id: string, c: Connection & { context: { system: string; history: Turn[]; user: string; tools?: Tool[]; agent?: string } }) {
  const db = admin();
  const finish = (a: Record<string, unknown>) => db.rpc("ai_finish_prompt", { p_id: id, p_answer: null, p_error: null, p_model: null, p_in: null, p_out: null, ...a });
  const signal = AbortSignal.timeout(LIMIT_MS);
  const work: Work | undefined = c.context.tools && {
    tools: [...c.context.tools, ...toolsFor(c.context.agent)], until: Date.now() + WRAP_UP_MS,
    async run(name, args) {
      if (toolsFor(c.context.agent).some((t) => t.name === name)) {
        try { return await lookup(name, args, signal); }
        catch (e) { if (signal.aborted) throw e; return { error: "The lookup did not work. Try again in a moment." }; }
      }
      const { data, error } = await db.rpc("agent_tool", { p_prompt: id, p_name: name, p_args: args });
      if (error) { console.error("squad-ai tool", name, error.message); return { error: "That did not work" }; }
      return data;
    },
  };
  try {
    const r = await ask(c, c.context.system, c.context.history, c.context.user, signal, work);
    const { error } = await finish({ p_answer: r.text, p_model: r.model, p_in: r.input, p_out: r.output });
    if (error) console.error("squad-ai finish", error.message);
  } catch (e) {
    await finish({ p_error: message(e) });
  }
}

export async function handle(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  const me = await caller(req);
  if (!me) return json({ error: "Sign in again" }, 401);
  const body = await req.json().catch(() => ({}));
  const db = admin();

  if (body.action === "run") {
    const { data, error } = await db.rpc("ai_claim_prompt", { p_id: body.prompt, p_user: me.id });
    if (error) return json({ error: "Could not start this question" }, 400);
    if (!data) return json({ error: "This question was already answered or is not yours" }, 409);
    // Answer in the background: the page watches the question's row, so a slow model can't time the request out.
    const job = run(body.prompt, data);
    if (typeof EdgeRuntime !== "undefined") EdgeRuntime.waitUntil(job); else await job;
    return json({ status: "running" }, 202);
  }

  if (body.action === "models" || body.action === "test") {
    const { data: c, error } = await db.rpc("ai_connection_secret", { p_id: body.connection, p_user: me.id });
    if (error || !c) return json({ error: "Connection not found" }, 404);
    const mark = (ok: boolean, why: string | null) => db.rpc("ai_mark_connection", { p_id: c.id, p_ok: ok, p_error: why });
    try {
      if (body.action === "models") return json({ models: await listModels(c, AbortSignal.timeout(30_000)) });
      const r = await ask(c, "This is a connection test.", [], "Reply with the single word OK.", AbortSignal.timeout(60_000));
      await mark(true, null);
      return json({ ok: true, model: r.model });
    } catch (e) {
      const why = message(e);
      await mark(false, why);
      return json({ error: why }, 422);
    }
  }
  return json({ error: "Unknown action" }, 400);
}

if (import.meta.main) Deno.serve(handle);
