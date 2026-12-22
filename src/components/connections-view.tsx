"use client";

import { Check, Copy, Download, ExternalLink, KeyRound, Laptop, Loader2, Plug, Star, Trash2 } from "lucide-react";
import { useCallback, useEffect, useMemo, useState } from "react";
import { Chip, Empty } from "@/components/ui";
import { type AiConnection, callFunction, loadConnections, planOnline, PROVIDERS, providerName } from "@/lib/ask";
import { relTime } from "@/lib/format";
import { supabaseBrowser } from "@/lib/supabase/client";

type SB = ReturnType<typeof supabaseBrowser>;

export function CopyButton({ text, label = "Copy" }: { text: string; label?: string }) {
  const [done, setDone] = useState(false);
  return (
    <button type="button" className="btn-ghost h-7 shrink-0 gap-1.5 px-2" onClick={async () => { await navigator.clipboard.writeText(text); setDone(true); setTimeout(() => setDone(false), 1500); }}>
      {done ? <Check size={13} /> : <Copy size={13} />}{done ? "Copied" : label}
    </button>
  );
}

function Status({ c }: { c: AiConnection }) {
  if (c.kind === "plan") return planOnline(c) ? <Chip tone="green" dot>online</Chip> : <Chip dot>bridge is off</Chip>;
  return c.status === "ok" ? <Chip tone="green" dot>working</Chip> : c.status === "error" ? <Chip tone="red" dot>problem</Chip> : <Chip tone="amber" dot>not tested</Chip>;
}

function Row({ c, sb, reload }: { c: AiConnection; sb: SB; reload: () => Promise<void> }) {
  const [busy, setBusy] = useState<string | null>(null);
  const [models, setModels] = useState<string[]>([]);
  const [model, setModel] = useState(c.model ?? "");
  const [note, setNote] = useState<{ ok: boolean; text: string } | null>(null);
  const [confirm, setConfirm] = useState(false);

  async function act(name: string, fn: () => PromiseLike<unknown>, done?: string) {
    setBusy(name); setNote(null);
    try {
      const r = (await fn()) as { error?: { message: string } | null } | null;
      if (r?.error) throw new Error(r.error.message);
      if (done) setNote({ ok: true, text: done });
    } catch (e) { setNote({ ok: false, text: (e as Error).message }); }
    setBusy(null);
    await reload();
  }
  const fetchModels = async () => { setModels((await callFunction<{ models: string[] }>(sb, "squad-ai", { action: "models", connection: c.id })).models); };
  const list = `models-${c.id}`;

  return (
    <li className="space-y-3 px-4 py-4">
      <div className="flex flex-wrap items-center gap-2">
        <span className="font-medium">{c.label}</span>
        <span className="text-[12px] text-ink-3">{providerName(c.provider)}{c.key_hint && ` · key ending ${c.key_hint}`}</span>
        <Status c={c} />
        {c.is_default && <Chip tone="accent">default</Chip>}
        <span className="ml-auto text-[11.5px] text-ink-3">{c.last_used_at ? `used ${relTime(c.last_used_at)}` : "not used yet"}</span>
      </div>
      <div className="flex flex-wrap items-end gap-2">
        <div className="min-w-[200px] flex-1">
          <label className="label" htmlFor={`m-${c.id}`}>Model</label>
          <input id={`m-${c.id}`} list={list} className="input h-9" value={model} onChange={(e) => setModel(e.target.value)}
            onFocus={() => { if (c.kind === "api_key" && !models.length && !busy) void act("models", fetchModels); }}
            placeholder={c.kind === "plan" ? "Your plan's usual model" : c.provider === "anthropic" ? "claude-opus-5-6 (default)" : "Pick or type a model"} />
          <datalist id={list}>{models.map((m) => <option key={m} value={m} />)}</datalist>
        </div>
        {model.trim() !== (c.model ?? "") && (
          <button className="btn-primary h-9" disabled={!!busy} onClick={() => act("save", () => sb.rpc("save_ai_connection", { p_provider: c.provider, p_model: model, p_id: c.id }), "Model saved.")}>Save model</button>
        )}
        {c.kind === "api_key" && (
          <button className="btn h-9" disabled={!!busy || (!c.model && c.provider !== "anthropic")} title={!c.model && c.provider !== "anthropic" ? "Pick a model first" : undefined}
            onClick={() => act("test", () => callFunction(sb, "squad-ai", { action: "test", connection: c.id }), "It works.")}>
            {busy === "test" && <Loader2 size={13} className="animate-spin" />} Test
          </button>
        )}
        {!c.is_default && <button className="btn h-9 gap-1.5" disabled={!!busy} onClick={() => act("default", () => sb.rpc("set_default_ai_connection", { p_id: c.id }))}><Star size={13} /> Make default</button>}
        {confirm
          ? <span className="flex gap-2"><button className="btn h-9 text-rose-300" disabled={!!busy} onClick={() => act("delete", () => sb.rpc("delete_ai_connection", { p_id: c.id }))}>Delete for good</button><button className="btn-ghost h-9" onClick={() => setConfirm(false)}>Keep</button></span>
          : <button className="btn-ghost h-9 px-2" aria-label={`Delete ${c.label}`} title="Delete" onClick={() => setConfirm(true)}><Trash2 size={14} /></button>}
      </div>
      {busy === "models" && <p className="text-[12px] text-ink-3">Loading the models this key can use…</p>}
      {(note || c.last_error) && <p role="status" className={`text-[12.5px] ${note?.ok ? "text-emerald-300" : "text-rose-300"}`}>{note?.text ?? c.last_error}</p>}
    </li>
  );
}

function AddKey({ sb, reload, live }: { sb: SB | null; reload: () => Promise<void>; live: boolean }) {
  const [provider, setProvider] = useState("anthropic");
  const [key, setKey] = useState("");
  const [label, setLabel] = useState("");
  const [url, setUrl] = useState("");
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<{ ok: boolean; text: string } | null>(null);
  const p = PROVIDERS.find((x) => x.id === provider)!;

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    if (!sb) return;
    setBusy(true); setNote(null);
    const { error } = await sb.rpc("save_ai_connection", { p_provider: provider, p_label: label || p.name.replace(/ \(.*/, ""), p_api_key: key, p_base_url: provider === "custom" ? url : null });
    setBusy(false);
    if (error) { setNote({ ok: false, text: error.message }); return; }
    setKey(""); setLabel(""); setUrl("");
    setNote({ ok: true, text: provider === "anthropic" ? "Saved. Press Test to check it." : "Saved. Now pick its model above, then press Test." });
    await reload();
  }
  return (
    <form onSubmit={submit} className="card space-y-3 p-4" autoComplete="off">
      <h2 className="flex items-center gap-2 font-medium"><KeyRound size={15} className="text-ink-3" /> Add an API key</h2>
      <p className="text-[12.5px] text-ink-3">Billed per use by the provider. The key is encrypted and only the server can read it; nobody can view it again here.</p>
      <div>
        <label className="label" htmlFor="provider">Provider</label>
        <select id="provider" className="input h-9" value={provider} onChange={(e) => setProvider(e.target.value)}>{PROVIDERS.map((x) => <option key={x.id} value={x.id}>{x.name}</option>)}</select>
        {p.keys && <a className="mt-1.5 inline-flex items-center gap-1 text-[12px] text-accent-2 hover:underline" href={p.keys} target="_blank" rel="noopener noreferrer">Get a key <ExternalLink size={11} /></a>}
        {p.note && <p className="mt-1.5 text-[12px] text-ink-3">{p.note}</p>}
      </div>
      {provider === "custom" && (
        <div><label className="label" htmlFor="url">Address</label><input id="url" type="url" required className="input h-9" value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://api.example.com/v1" /></div>
      )}
      <div><label className="label" htmlFor="key">API key</label><input id="key" type="password" required autoComplete="off" spellCheck={false} data-1p-ignore className="input h-9" value={key} onChange={(e) => setKey(e.target.value)} placeholder="Paste the key" /></div>
      <div><label className="label" htmlFor="label">Name (optional)</label><input id="label" className="input h-9" maxLength={60} value={label} onChange={(e) => setLabel(e.target.value)} placeholder={p.name.replace(/ \(.*/, "")} /></div>
      <button className="btn-primary h-9" disabled={!live || busy}>{busy && <Loader2 size={13} className="animate-spin" />} Save key</button>
      {note && <p role="status" className={`text-[12.5px] ${note.ok ? "text-emerald-300" : "text-rose-300"}`}>{note.text}</p>}
    </form>
  );
}

const Cmd = ({ children }: { children: string }) => (
  <div className="mt-1.5 flex items-center gap-2 rounded-[8px] border border-line bg-panel-2 py-1 pl-3 pr-1"><code className="min-w-0 flex-1 overflow-x-auto whitespace-nowrap text-[12.5px]">{children}</code><CopyButton text={children} /></div>
);

export function ConnectionsView({ live }: { live: boolean }) {
  const sb = useMemo(() => (live ? supabaseBrowser() : null), [live]);
  const [rows, setRows] = useState<AiConnection[] | null>(live ? null : []);
  const [error, setError] = useState<string | null>(null);
  const reload = useCallback(async () => {
    if (!sb) return;
    try { setRows(await loadConnections(sb)); setError(null); } catch (e) { setError((e as Error).message); }
  }, [sb]);
  useEffect(() => { void reload(); const id = setInterval(reload, 10_000); return () => clearInterval(id); }, [reload]);

  return (
    <div className="grid items-start gap-5 p-4 md:p-8 xl:grid-cols-[1.4fr_1fr]">
      <div className="space-y-5">
        <section className="card" aria-label="Your connections">
          <h2 className="flex items-center gap-2 border-b border-line px-4 py-3 font-medium"><Plug size={15} className="text-ink-3" /> Your connections</h2>
          {error && <p role="alert" className="px-4 py-3 text-[13px] text-rose-300">{error}</p>}
          {rows === null ? (!error && <div className="flex justify-center py-10 text-ink-3"><Loader2 size={18} className="animate-spin" aria-label="Loading" /></div>)
            : rows.length === 0 ? <Empty title="Nothing connected yet">{live ? "Add an API key, or connect a monthly plan you already pay for." : "Demo mode: sign in to the live CRM to connect an AI."}</Empty>
              : <ul className="divide-y divide-line">{rows.map((c) => <Row key={c.id} c={c} sb={sb!} reload={reload} />)}</ul>}
        </section>

        <section className="card space-y-3 p-4" aria-label="Use a monthly plan">
          <h2 className="flex items-center gap-2 font-medium"><Laptop size={15} className="text-ink-3" /> Use a monthly plan you already pay for</h2>
          <p className="text-[13px] text-ink-2">
            Claude (Pro, Max) and ChatGPT (Plus, Pro) plans have no key to paste: they only work through the company&apos;s own app, signed in by you.
            So a small program on your computer passes your questions to that app. Your Claude and ChatGPT sign-ins never leave your computer.
          </p>
          <ol className="list-decimal space-y-3 pl-5 text-[13px] text-ink-2 marker:text-ink-3">
            <li>Install <a className="text-accent-2 hover:underline" href="https://nodejs.org" target="_blank" rel="noopener noreferrer">Node.js</a> (version 20 or newer), then open Terminal (Mac) or PowerShell (Windows).</li>
            <li>For your <b className="text-ink">Claude plan</b>, install Claude Code and sign in:<Cmd>npm install -g @anthropic-ai/claude-code</Cmd><Cmd>claude auth login</Cmd></li>
            <li>For your <b className="text-ink">ChatGPT plan</b>, install Codex and sign in:<Cmd>npm install -g @openai/codex</Cmd><Cmd>codex login</Cmd></li>
            <li>Download the bridge, then start it. It asks for your Squad CRM login the first time.
              <div className="mt-1.5">{live ? <a className="btn w-fit gap-1.5" href="/connections/bridge" download="squad-bridge.mjs"><Download size={13} /> Download squad-bridge.mjs</a> : <span className="text-ink-3">(available in the live CRM)</span>}</div>
              <Cmd>{'node "$HOME/Downloads/squad-bridge.mjs"'}</Cmd></li>
          </ol>
          <p className="text-[12.5px] text-ink-3">Your plan appears above as soon as the bridge starts. It works from your phone too, as long as that computer is on and the window stays open. Questions count toward your plan&apos;s normal limits. Each owner connects their own plan.</p>
        </section>
      </div>
      <AddKey sb={sb} reload={reload} live={live} />
    </div>
  );
}
