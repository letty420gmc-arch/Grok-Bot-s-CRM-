// Writes the agents' answers in team chat with the AI an owner connected for it. Only the database calls this
// (when a message arrives, and once a minute while something waits); its password is checked by chat_claim.
import { admin, json } from "../_shared/http.ts";
import { message } from "../squad-ai/errors.ts";
import { ask, type Connection, type Turn } from "../squad-ai/providers.ts";

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;
const LIMIT_MS = 140_000; // the free plan stops a function after 150 seconds
const AT_ONCE = 4;

type Job = Connection & { message: number; agent: string; try: number; context: { system: string; history: Turn[]; user: string } };

async function answer(job: Job) {
  const db = admin();
  const finish = (a: Record<string, unknown>) => db.rpc("chat_finish", {
    p_message: job.message, p_agent: job.agent, p_try: job.try, p_connection: job.id,
    p_answer: null, p_error: null, p_model: null, p_in: null, p_out: null, ...a,
  });
  try {
    const r = await ask(job, job.context.system, job.context.history, job.context.user, AbortSignal.timeout(LIMIT_MS));
    const { error } = await finish({ p_answer: r.text, p_model: r.model, p_in: r.input, p_out: r.output });
    if (error) console.error("squad-chat finish", error.message);
  } catch (e) {
    await finish({ p_error: message(e) });
  }
}

export async function handle(req: Request): Promise<Response> {
  const secret = req.headers.get("x-squad-chat");
  if (req.method !== "POST" || !secret) return json({ error: "Not allowed" }, 401);
  const db = admin(), jobs: Job[] = [];
  while (jobs.length < AT_ONCE) {
    const { data, error } = await db.rpc("chat_claim", { p_secret: secret });
    if (error) console.error("squad-chat claim", error.message);
    if (error || !data) break;
    jobs.push(data);
  }
  const work = Promise.all(jobs.map(answer));
  if (typeof EdgeRuntime !== "undefined") EdgeRuntime.waitUntil(work); else await work;
  return json({ started: jobs.length }, 202);
}

if (import.meta.main) Deno.serve(handle);
