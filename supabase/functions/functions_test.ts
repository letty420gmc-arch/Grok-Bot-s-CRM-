// Run: npx deno test --allow-net --allow-env supabase/functions   (everything outside is faked; no network, no keys)
const PORT = 8931, FAKE = `http://localhost:${PORT}`, KEY = "sk-secret-key-1234";
Deno.env.set("SUPABASE_URL", FAKE); Deno.env.set("SUPABASE_ANON_KEY", "anon"); Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");
Deno.env.set("ANTHROPIC_TEST_URL", `${FAKE}/anthropic`);

const eq = (a: unknown, b: unknown, m: string) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${m}: got ${JSON.stringify(a)}, expected ${JSON.stringify(b)}`); };
const ok = (v: unknown, m: string) => { if (!v) throw new Error(m); };

let connection: Record<string, unknown> = {}, finished: any = null, marked: any = null, sent: any = null, updated: any = null, claimed = false;
const jobs: any[] = [], posted: any[] = [];
const J = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "content-type": "application/json" } });
const sse = (events: any[]) => new Response(events.map((e) => `event: ${e.type}\ndata: ${JSON.stringify(e)}\n\n`).join(""), { headers: { "content-type": "text/event-stream" } });

const server = Deno.serve({ port: PORT, onListen() {} }, async (req) => {
  const path = new URL(req.url).pathname, body = req.method === "GET" ? null : await req.json().catch(() => null);
  const who = req.headers.get("authorization");
  if (path === "/auth/v1/user") return who === "Bearer letty" ? J({ id: "u-letty", email: "l@x" }) : J({ msg: "bad" }, 401);
  if (path.startsWith("/auth/v1/admin/users/")) { eq(who, "Bearer service", "admin call uses the service key"); updated = { id: path.split("/").pop(), ...body }; return J({ id: updated.id, email: "jordan@x" }); }
  if (path.endsWith("/ai_claim_prompt")) {
    eq([who, body.p_user], ["Bearer service", "u-letty"], "claim is made for the caller"); if (claimed) return J(null); claimed = true;
    return J({ ...connection, key: KEY, context: { system: "You are Hunter", history: [{ q: "a", a: "b" }], user: "hello" } });
  }
  if (path.endsWith("/chat_claim")) { eq(who, "Bearer service", "claim uses the service key"); return J(body.p_secret === "pw" ? jobs.shift() ?? null : null); }
  if (path.endsWith("/chat_finish")) { posted.push(body); return J(null); }
  if (path.endsWith("/ai_connection_secret")) return J({ ...connection, key: KEY });
  if (path.endsWith("/ai_finish_prompt")) { finished = body; return J(null); }
  if (path.endsWith("/ai_mark_connection")) { marked = body; return J(null); }
  if (path.endsWith("/authorize_login_reset")) { eq(who, "Bearer letty", "reset is authorised as the caller"); return body.p_agent === "jordan" ? J("11111111-1111-4111-8111-111111111111") : J({ message: "Only Marvin can change that password", code: "42501" }, 403); }
  if (path === "/anthropic/v1/messages") {
    sent = body; eq(req.headers.get("x-api-key") ?? who, req.headers.has("x-api-key") ? KEY : `Bearer ${KEY}`, "anthropic key");
    const stop = body.messages.at(-1).content === "hello" ? "end_turn" : "refusal";
    return sse([
      { type: "message_start", message: { id: "m", type: "message", role: "assistant", content: [], model: "claude-opus-5-6", stop_reason: null, stop_sequence: null, usage: { input_tokens: 10, output_tokens: 1, cache_read_input_tokens: 5, cache_creation_input_tokens: 0 } } },
      { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } },
      { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "Hi Letty" } },
      { type: "content_block_stop", index: 0 },
      { type: "message_delta", delta: { stop_reason: stop, stop_sequence: null }, usage: { output_tokens: 7 } },
      { type: "message_stop" }]);
  }
  return J({ error: "unexpected " + path }, 500);
});

const { handle } = await import("./squad-ai/index.ts");
const chat = (await import("./squad-chat/index.ts")).handle;
const logins = (await import("./squad-logins/index.ts")).handle;
const { baseUrl, explain, listModels, ask } = await import("./squad-ai/providers.ts");
const post = (h: (r: Request) => Promise<Response>, body: unknown, token = "letty") =>
  h(new Request("http://f/", { method: "POST", headers: token ? { authorization: `Bearer ${token}` } : {}, body: JSON.stringify(body) }));
const opts = { sanitizeResources: false, sanitizeOps: false };

Deno.test({ name: "refuses callers who are not signed in", ...opts, fn: async () => {
  eq((await post(handle, { action: "run", prompt: "p" }, "")).status, 401, "no token");
  eq((await post(handle, { action: "run", prompt: "p" }, "stolen")).status, 401, "bad token");
  eq((await post(logins, { agent: "jordan" }, "")).status, 401, "logins, no token");
} });

Deno.test({ name: "answers with Claude, once, and never returns the key", ...opts, fn: async () => {
  connection = { id: "c", provider: "anthropic", model: null, base_url: null };
  const r = await post(handle, { action: "run", prompt: "p" });
  eq(r.status, 202, "accepted"); ok(!(await r.text()).includes(KEY), "key leaked");
  eq([finished.p_answer, finished.p_in, finished.p_out, finished.p_model], ["Hi Letty", 15, 7, "claude-opus-5-6"], "saved answer");
  eq([sent.model, sent.fallbacks, sent.system, sent.messages.length], ["claude-opus-5-6", "default", "You are Hunter", 3], "request");
  eq((await post(handle, { action: "run", prompt: "p" })).status, 409, "second run refused");
} });

Deno.test({ name: "a refusal becomes a clear error", ...opts, fn: async () => {
  const r = await post(handle, { action: "test", connection: "c" });
  eq(r.status, 422, "status"); eq(marked.p_ok, false, "marked"); ok(/declined/.test(marked.p_error), marked.p_error);
} });

Deno.test({ name: "OpenAI-style providers", ...opts, fn: async () => {
  const real = globalThis.fetch; let seen: any;
  const c = { id: "c", provider: "openai", model: "m1", base_url: null, key: KEY };
  try {
    globalThis.fetch = ((u: string, i: any) => { seen = { u, i }; return Promise.resolve(u.endsWith("/models")
      ? J({ data: [{ id: "chat-b" }, { id: "text-embedding-3" }, { id: "chat-a" }] })
      : J({ model: "m1-x", choices: [{ message: { content: "<think>hmm</think>Hello" } }], usage: { prompt_tokens: 3, completion_tokens: 2 } })); }) as typeof fetch;
    eq(await listModels(c, AbortSignal.timeout(999)), ["chat-a", "chat-b"], "models");
    eq(await ask(c, "s", [], "u", AbortSignal.timeout(999)), { text: "Hello", model: "m1-x", input: 3, output: 2 }, "answer");
    eq([seen.u, seen.i.redirect, seen.i.headers.authorization], ["https://api.openai.com/v1/chat/completions", "manual", `Bearer ${KEY}`], "request");
    globalThis.fetch = (() => Promise.resolve(J({ error: { message: `Incorrect API key ${KEY}` } }, 401))) as typeof fetch;
    const e = await ask(c, "s", [], "u", AbortSignal.timeout(999)).catch((e) => e.message);
    ok(/refused/.test(e) && !e.includes(KEY), e);
  } finally { globalThis.fetch = real; }
} });

Deno.test("custom addresses must be public", () => {
  const t = (u: string) => { try { return baseUrl({ provider: "custom", base_url: u }); } catch { return null; } };
  eq(t("https://api.example.com/v1/"), "https://api.example.com/v1", "public");
  for (const u of ["http://api.example.com", "https://127.0.0.1", "https://[::1]", "https://2130706433", "https://metadata.google.internal", "https://localhost", "https://a.example.com:8080", "https://u:p@example.com", "nope"]) eq(t(u), null, u);
  ok(/credit/.test(explain(400, "Your credit balance is too low", KEY)), "billing");
});

Deno.test({ name: "team chat: answers what is waiting, only with the password", ...opts, fn: async () => {
  const call = (pw?: string) => chat(new Request("http://f/", { method: "POST", headers: pw ? { "x-squad-chat": pw } : {}, body: "{}" }));
  const job = (message: number, user: string) => ({ id: "c", provider: "anthropic", model: null, base_url: null, key: KEY, message, agent: "jordan", try: 1, context: { system: "You are Jordan", history: [], user } });
  jobs.push(job(7, "hello"), job(8, "something else"));
  eq((await call()).status, 401, "no password");
  eq(await (await call("nope")).json(), { started: 0 }, "wrong password");
  const r = await call("pw"), text = await r.text();
  eq([r.status, text], [202, '{"started":2}'], "both taken"); ok(!text.includes(KEY), "key leaked");
  const by = (m: number) => posted.find((p) => p.p_message === m);
  eq([by(7).p_answer, by(7).p_agent, by(7).p_try, by(7).p_connection, by(7).p_in], ["Hi Letty", "jordan", 1, "c", 15], "posted");
  ok(by(8).p_answer === null && /declined/.test(by(8).p_error), "a failure is reported");
} });

Deno.test({ name: "new login password", ...opts, fn: async () => {
  const r = await (await post(logins, { agent: "jordan" })).json();
  eq([updated.id, updated.password], ["11111111-1111-4111-8111-111111111111", r.password], "set on the right account");
  ok(/^([a-zA-Z2-9]{6}-){3}[a-zA-Z2-9]{6}$/.test(r.password), r.password); updated = null;
  const no = await post(logins, { agent: "marvin" });
  eq([no.status, updated], [403, null], "the other owner is refused");
  await server.shutdown();
} });
