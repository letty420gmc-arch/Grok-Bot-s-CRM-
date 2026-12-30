// Run: npx deno test --allow-net --allow-env supabase/functions   (everything outside is faked; no network, no keys)
const PORT = 8931, FAKE = `http://localhost:${PORT}`, KEY = "sk-secret-key-1234";
Deno.env.set("SUPABASE_URL", FAKE); Deno.env.set("SUPABASE_ANON_KEY", "anon"); Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");
Deno.env.set("ANTHROPIC_TEST_URL", `${FAKE}/anthropic`);

const eq = (a: unknown, b: unknown, m: string) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${m}: got ${JSON.stringify(a)}, expected ${JSON.stringify(b)}`); };
const ok = (v: unknown, m: string) => { if (!v) throw new Error(m); };

let connection: Record<string, unknown> = {}, finished: any = null, marked: any = null, sent: any = null, updated: any = null, claimed = false;
let extra: Record<string, unknown> = {}; const tooled: any[] = [];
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
    return J({ ...connection, key: KEY, context: { system: "You are Hunter", history: [{ q: "a", a: "b" }], user: "hello", ...extra } });
  }
  if (path.endsWith("/agent_tool")) { eq(who, "Bearer service", "tools use the service key"); tooled.push(body); return J(body.p_args.p_business === "Bad" ? { error: "p_city is required" } : { status: "created", code: "SQ-1" }); }
  if (path.endsWith("/chat_claim")) { eq(who, "Bearer service", "claim uses the service key"); return J(body.p_secret === "pw" ? jobs.shift() ?? null : null); }
  if (path.endsWith("/chat_finish")) { posted.push(body); return J(null); }
  if (path.endsWith("/ai_connection_secret")) return J({ ...connection, key: KEY });
  if (path.endsWith("/ai_finish_prompt")) { finished = body; return J(null); }
  if (path.endsWith("/ai_mark_connection")) { marked = body; return J(null); }
  if (path.endsWith("/authorize_login_reset")) { eq(who, "Bearer letty", "reset is authorised as the caller"); return body.p_agent === "jordan" ? J("11111111-1111-4111-8111-111111111111") : J({ message: "Only Marvin can change that password", code: "42501" }, 403); }
  if (path === "/anthropic/v1/messages") {
    sent = body; eq(req.headers.get("x-api-key") ?? who, req.headers.has("x-api-key") ? KEY : `Bearer ${KEY}`, "anthropic key");
    if (body.tools && body.messages.length === 3) return sse([
      { type: "message_start", message: { id: "m", type: "message", role: "assistant", content: [], model: "claude-opus-5-6", stop_reason: null, stop_sequence: null, usage: { input_tokens: 10, output_tokens: 1 } } },
      { type: "content_block_start", index: 0, content_block: { type: "tool_use", id: "t1", name: "create_lead", input: {} } },
      { type: "content_block_delta", index: 0, delta: { type: "input_json_delta", partial_json: '{"p_business":"Bad"}' } },
      { type: "content_block_stop", index: 0 },
      { type: "message_delta", delta: { stop_reason: "tool_use", stop_sequence: null }, usage: { output_tokens: 7 } }, { type: "message_stop" }]);
    const stop = body.tools || body.messages.at(-1).content === "hello" ? "end_turn" : "refusal";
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

Deno.test({ name: "does a job with Claude: runs the tool, reports back, then answers", ...opts, fn: async () => {
  connection = { id: "c", provider: "anthropic", model: null, base_url: null }; claimed = false; tooled.length = 0;
  extra = { agent: "hunter", tools: [{ name: "create_lead", description: "Add", parameters: { type: "object", properties: {} } }] };
  await post(handle, { action: "run", prompt: "p" }); extra = {};
  eq(tooled, [{ p_prompt: "p", p_name: "create_lead", p_args: { p_business: "Bad" } }], "ran the tool for this question");
  const back = sent.messages.at(-1).content[0];
  eq([back.type, back.tool_use_id, back.is_error, back.content], ["tool_result", "t1", true, '{"error":"p_city is required"}'], "the refusal goes back");
  eq(sent.tools.map((t: any) => t.name), ["create_lead", "find_businesses", "check_website"], "Hunter can look things up too");
  eq([finished.p_answer, finished.p_out], ["Hi Letty", 14], "final answer, tokens added up");
} });

Deno.test({ name: "does a job with DeepSeek and the like", ...opts, fn: async () => {
  const real = globalThis.fetch, bodies: any[] = [], ran: any[] = []; let noTools = false, busy = false;
  const c = { id: "c", provider: "deepseek", model: "m1", base_url: null, key: KEY };
  const work = { tools: [{ name: "create_lead", description: "Add", parameters: { type: "object" } }], until: Date.now() + 60_000, run: (n: string, a: any) => { ran.push([n, a]); return Promise.resolve({ status: "created" }); } };
  try {
    globalThis.fetch = ((_: string, i: any) => {
      const b = JSON.parse(i.body); bodies.push(b);
      if (noTools && b.tools) return Promise.resolve(J({ error: { message: "This model does not support tools" } }, 400));
      const say = !b.tools || (!busy && bodies.length === 2) || b.tool_choice === "none";
      return Promise.resolve(J({ model: "m1", usage: { prompt_tokens: 3, completion_tokens: 2 }, choices: [{ finish_reason: say ? "stop" : "tool_calls", message: say ? { content: "Done" }
        : { content: null, reasoning_content: "hm", tool_calls: [{ id: "a", type: "function", function: { name: "create_lead", arguments: '{"p_business":"Cafe"}' } }, { id: "b", type: "function", function: { name: "create_lead", arguments: "{oops" } }] } }] }));
    }) as typeof fetch;
    eq(await ask(c, "s", [], "u", AbortSignal.timeout(9999), work), { text: "Done", model: "m1", input: 6, output: 4 }, "answer");
    eq(ran, [["create_lead", { p_business: "Cafe" }]], "broken arguments never run");
    eq(bodies[1].messages.slice(-3).map((m: any) => [m.role, m.tool_call_id ?? m.reasoning_content]), [["assistant", "hm"], ["tool", "a"], ["tool", "b"]], "conversation");

    bodies.length = 0; busy = true;
    eq((await ask(c, "s", [], "u", AbortSignal.timeout(9999), work)).text, "Done", "a busy agent is stopped");
    eq([bodies.length, bodies.at(-1).tool_choice, /Stop using tools/.test(bodies.at(-1).messages.at(-1).content)], [21, "none", true], "after 20 steps it sums up");

    bodies.length = 0; noTools = true;
    eq((await ask(c, "s", [], "u", AbortSignal.timeout(9999), work)).text, "Done", "a model without tools still answers");
    ok(/cannot use the tools/.test(bodies[1].messages[0].content), "and knows it can't act");
  } finally { globalThis.fetch = real; }
} });

Deno.test({ name: "looks up businesses and websites", ...opts, fn: async () => {
  const { lookup, publicUrl, toolsFor } = await import("./squad-ai/lookup.ts");
  const real = globalThis.fetch, seen: string[] = []; let q = "";
  try {
    globalThis.fetch = ((u: string | URL, i: any) => {
      const url = String(u); seen.push(url);
      if (url.includes("nominatim")) return Promise.resolve(J([{ display_name: "Austin", boundingbox: ["30.0", "30.5", "-97.9", "-97.5"], address: { country_code: "us" } }]));
      if (url.includes("overpass")) { q = i.body.get("data"); return Promise.resolve(J({ elements: [{ type: "node", id: 5, tags: { name: "Joe", phone: "+1 512", "addr:street": "Main", "addr:housenumber": "1" } }, { type: "node", id: 6, tags: { name: "Chain", brand: "Chain" } }] })); }
      if (url === "https://old.example.com/") return Promise.resolve(new Response(null, { status: 301, headers: { location: "https://new.example.com/" } }));
      if (url === "https://evil.example.com/") return Promise.resolve(new Response(null, { status: 302, headers: { location: "http://169.254.169.254/" } }));
      return Promise.resolve(new Response('<title>Joe</title><script>x</script><a href="mailto:joe@x.com">Hi</a> &copy; Copyright 2014', { headers: { "content-type": "text/html" } }));
    }) as typeof fetch;
    const go = (n: string, a: any) => lookup(n, a, AbortSignal.timeout(9999)) as Promise<any>;
    const r = await go("find_businesses", { kind: "cafe", city: "Austin", website: "missing" });
    eq([r.country_code, r.businesses.length, r.businesses[0].street, r.businesses[0].source_url], ["US", 1, "1 Main", "https://www.openstreetmap.org/node/5"], "map");
    ok(q.includes('[bbox:30,-97.9,30.5,-97.5]') && q.includes('[!"website"]'), q);
    ok((await go("find_businesses", { kind: "cafe];x", city: "Austin" })).error, "only known kinds");
    const w = await go("check_website", { url: "old.example.com" });
    eq([w.url, w.title, w.made_for_phones, w.contact_links, w.copyright_year], ["https://new.example.com/", "Joe", false, ["mailto:joe@x.com"], "2014"], "website");
    ok((await go("check_website", { url: "https://evil.example.com" })).error, "never inside a network");
    ok(!seen.some((u) => u.includes("169.254")), "not even asked");
  } finally { globalThis.fetch = real; }
  for (const u of ["http://127.0.0.1", "https://[::1]", "https://localhost", "https://db.internal", "file:///etc/passwd", "https://u:p@example.com"]) eq(publicUrl(u), null, u);
  eq([toolsFor("hunter").length, toolsFor("jordan").length, toolsFor("dana").length], [2, 1, 0], "who may look up");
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
