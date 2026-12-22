#!/usr/bin/env node
/**
 * Squad plan bridge: lets Squad CRM and Squad World use the Claude or ChatGPT plan you already pay for.
 *
 *   node squad-bridge.mjs            start (first run asks for your Squad CRM email and password)
 *   node squad-bridge.mjs --logout   forget the Squad CRM sign-in on this computer
 *
 * It runs on YOUR computer and answers only the questions YOU ask, with the official Claude Code (`claude`) and
 * Codex (`codex`) programs, signed in by you. It never reads or sends your Claude or ChatGPT sign-in anywhere.
 * Both programs run without tools, in an empty folder: a question can only produce text.
 * Needs Node 20 or newer, nothing else. Keep the window open while you want to use your plan.
 */
import { spawn } from "node:child_process";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { pathToFileURL } from "node:url";

const URL_ = process.env.SQUAD_URL || "__SUPABASE_URL__";
const KEY = process.env.SQUAD_KEY || "__SUPABASE_ANON_KEY__";
const SESSION_FILE = process.env.SQUAD_SESSION_FILE || join(homedir(), ".squad-bridge.json");
const POLL_MS = Number(process.env.SQUAD_POLL_MS || 2500);
const ANSWER_MS = 8 * 60_000;
const WINDOWS = process.platform === "win32";

// ---- the two official programs --------------------------------------------------------------------

/** Runs a program and collects its output. Question text only ever goes in through stdin, never the command line. */
export function run(cmd, args, { input = "", cwd, timeout = ANSWER_MS } = {}) {
  const env = { ...process.env };
  // An API key in the environment would be billed instead of the plan.
  for (const k of ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "OPENAI_API_KEY", "CODEX_API_KEY"]) delete env[k];
  return new Promise((resolve) => {
    // Windows starts npm-installed programs through the shell, which drops empty arguments unless quoted.
    const p = spawn(cmd, WINDOWS ? args.map((a) => (a === "" ? '""' : a)) : args, { cwd, env, shell: WINDOWS, windowsHide: true });
    let out = "", err = "";
    const timer = setTimeout(() => p.kill(), timeout);
    p.stdout.on("data", (d) => { out += d; });
    p.stderr.on("data", (d) => { err += d; });
    p.on("error", (e) => { clearTimeout(timer); resolve({ code: -1, out, err: e.message }); });
    p.on("close", (code) => { clearTimeout(timer); resolve({ code: code ?? -1, out, err }); });
    p.stdin.on("error", () => {});
    p.stdin.end(input);
  });
}

const modelArgs = (flag, model) => (model && /^[\w.:[\]/-]{1,100}$/.test(model) ? [flag, model] : []);
const transcript = ({ history = [], user }) => (history.length
  ? `<conversation_so_far>\n${history.map((h) => `Owner: ${h.q}\nYou: ${h.a}`).join("\n\n")}\n</conversation_so_far>\n\n${user}` : user);
const brief = (s) => s.replace(/\s+/g, " ").trim().slice(-300);

export const PLANS = {
  claude_plan: {
    name: "Claude plan", cmd: "claude", login: "claude auth login",
    ready: async () => {
      const r = await run("claude", ["auth", "status"], { timeout: 20_000 });
      try { return JSON.parse(r.out).loggedIn === true; } catch { return r.code === 0; }
    },
    async answer(dir, model, ctx) {
      await writeFile(join(dir, "system.txt"), ctx.system);
      const r = await run("claude", ["-p", "--tools", "", "--strict-mcp-config", "--safe-mode", "--disable-slash-commands",
        "--no-session-persistence", "--output-format", "json", "--system-prompt-file", "system.txt", ...modelArgs("--model", model)],
      { cwd: dir, input: transcript(ctx) });
      let j; try { j = JSON.parse(r.out); } catch { /* it failed before answering */ }
      if (!j || j.is_error || r.code !== 0) throw new Error(brief(String(j?.result ?? (r.err || r.out))) || "Claude Code stopped without an answer");
      const u = j.usage ?? {};
      return {
        text: j.result, model: Object.keys(j.modelUsage ?? {})[0] ?? model ?? "Claude plan",
        input: (u.input_tokens ?? 0) + (u.cache_read_input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0), output: u.output_tokens ?? 0,
      };
    },
  },
  codex_plan: {
    name: "ChatGPT plan (Codex)", cmd: "codex", login: "codex login",
    ready: async () => (await run("codex", ["login", "status"], { timeout: 20_000 })).code === 0,
    async answer(dir, model, ctx) {
      const off = ["shell_tool", "unified_exec", "apps", "plugins", "browser_use", "computer_use", "view_image", "image_generation"];
      const r = await run("codex", ["exec", "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral", "--ignore-user-config", "--no-subagents",
        ...off.flatMap((f) => ["--disable", f]), "--json", "-o", "answer.txt", ...modelArgs("--model", model), "-"],
      { cwd: dir, input: `${ctx.system}\n\n${transcript(ctx)}` });
      const text = await readFile(join(dir, "answer.txt"), "utf8").catch(() => "");
      const events = r.out.split("\n").flatMap((l) => { try { return [JSON.parse(l)]; } catch { return []; } });
      if (r.code !== 0 || !text.trim()) {
        const bad = events.findLast?.((e) => e.type === "turn.failed" || e.type === "error");
        throw new Error(brief(String(bad?.error?.message ?? bad?.message ?? r.err)) || "Codex stopped without an answer");
      }
      const u = events.findLast?.((e) => e.type === "turn.completed")?.usage ?? {};
      return { text, model: model ?? "ChatGPT plan", input: u.input_tokens ?? 0, output: u.output_tokens ?? 0 };
    },
  },
};

export async function answer(job) {
  const dir = await mkdtemp(join(tmpdir(), "squad-bridge-"));
  try { return await PLANS[job.provider].answer(dir, job.model, job.context); }
  finally { await rm(dir, { recursive: true, force: true }).catch(() => {}); }
}

// ---- Squad CRM ------------------------------------------------------------------------------------

let session = null;
async function auth(grant, body) {
  const res = await fetch(`${URL_}/auth/v1/token?grant_type=${grant}`, {
    method: "POST", headers: { apikey: KEY, "content-type": "application/json" }, body: JSON.stringify(body),
  });
  const j = await res.json().catch(() => ({}));
  if (!res.ok) { const e = new Error(j.error_description ?? j.msg ?? j.message ?? `Sign-in failed (${res.status})`); e.denied = res.status < 500; throw e; }
  session = { access: j.access_token, refresh: j.refresh_token, until: Date.now() + (j.expires_in - 60) * 1000 };
  await writeFile(SESSION_FILE, JSON.stringify({ refresh: session.refresh }), { mode: 0o600 });
}

async function rpc(fn, args) {
  if (Date.now() > session.until) await auth("refresh_token", { refresh_token: session.refresh });
  const res = await fetch(`${URL_}/rest/v1/rpc/${fn}`, {
    method: "POST", headers: { apikey: KEY, authorization: `Bearer ${session.access}`, "content-type": "application/json" }, body: JSON.stringify(args),
  });
  const text = await res.text();
  const j = text ? JSON.parse(text) : null;
  if (!res.ok) throw new Error(j?.message ?? `Squad CRM answered with error ${res.status}`);
  return j;
}

function question(label, hidden = false) {
  const rl = createInterface({ input: process.stdin, output: process.stdout, terminal: process.stdin.isTTY });
  return new Promise((resolve) => {
    rl.question(label, (a) => { rl.close(); if (hidden) process.stdout.write("\n"); resolve(a); });
    if (hidden) rl._writeToOutput = () => {}; // don't show the password
  });
}

async function signIn() {
  const saved = await readFile(SESSION_FILE, "utf8").then(JSON.parse).catch(() => null);
  if (saved?.refresh) {
    try { await auth("refresh_token", { refresh_token: saved.refresh }); return; }
    catch (e) { if (!e.denied) throw e; console.log("Your saved sign-in has ended. Sign in again."); }
  }
  console.log("Sign in with your Squad CRM email and password (not your Claude or ChatGPT one).");
  const email = (await question("Email: ")).trim();
  await auth("password", { email, password: await question("Password: ", true) });
}

const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const time = () => new Date().toLocaleTimeString();

async function main() {
  if (process.argv.includes("--logout")) {
    await rm(SESSION_FILE, { force: true });
    console.log("Signed out on this computer.");
    return;
  }
  if (URL_.startsWith("__")) throw new Error("Download this file from the AI connections page in Squad CRM: that copy knows where to connect.");
  const ready = [];
  for (const [id, p] of Object.entries(PLANS)) {
    if ((await run(p.cmd, ["--version"], { timeout: 20_000 })).code !== 0) console.log(`-  ${p.name}: ${p.cmd} is not installed`);
    else if (!(await p.ready())) console.log(`-  ${p.name}: installed, not signed in. Run: ${p.login}`);
    else { ready.push(id); console.log(`OK ${p.name}: ready`); }
  }
  if (!ready.length) throw new Error("Install and sign in to Claude Code or Codex first, then start this again.");
  await signIn();
  await rpc("bridge_hello", { p_providers: ready });
  console.log("\nConnected. Keep this window open; press Ctrl+C to stop.\n");

  let busy = null, down = false;
  for (;;) {
    try {
      if (busy) await rpc("bridge_hello", { p_providers: ready }); // still here, just thinking
      else {
        const job = await rpc("bridge_claim", { p_providers: ready });
        if (job) {
          console.log(`${time()}  Answering with your ${PLANS[job.provider].name}…`);
          busy = answer(job)
            .then((r) => ({ p_answer: r.text, p_model: r.model, p_in: r.input, p_out: r.output }), (e) => ({ p_answer: null, p_error: e.message }))
            .then(async (r) => {
              for (let i = 0; i < 5; i++) {
                try { await rpc("bridge_finish", { p_id: job.id, ...r }); break; } catch (e) { if (i === 4) console.log(`${time()}  Could not send the answer: ${e.message}`); await wait(2000); }
              }
              console.log(`${time()}  ${r.p_answer ? "Done." : `Failed: ${r.p_error}`}`);
            })
            .finally(() => { busy = null; });
        }
      }
      if (down) { console.log(`${time()}  Back online.`); down = false; }
    } catch (e) {
      if (e.denied) throw new Error("Your Squad CRM sign-in has ended. Start this again to sign in.");
      if (!down) { console.log(`${time()}  Can't reach Squad CRM (${e.message}). Retrying…`); down = true; }
    }
    await wait(down ? 10_000 : busy ? POLL_MS * 4 : POLL_MS);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => { console.error(`\n${e.message}`); process.exit(1); });
}
