"use client";

import { useT } from "#i18n";
import clsx from "clsx";
import { ArrowUp, Ban, Bot, Box, Check, Loader2, Plug, RotateCcw } from "lucide-react";
import Link from "next/link";
import { Fragment, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { AgentAvatar, Empty } from "@/components/ui";
import { ACTION_LABELS, type AgentAction, type AgentPrompt, type AiConnection, type AskAgent, askAgent, blocks, FIRST_JOBS, isWaiting, loadConnections, loadPrompts, refusal, usable } from "@/lib/ask";
import { relTime } from "@/lib/format";
import { supabaseBrowser } from "@/lib/supabase/client";

const IDEAS: Record<"agency" | "gigs", string[]> = {
  agency: ["What did you do today?", "What is blocking you right now?", "What should we do next, and why?"],
  gigs: ["Which gigs should we go for first?", "What is blocking you right now?", "What did you do today?"],
};

function Inline({ text }: { text: string }) {
  return <>{text.split(/(\*\*[^*\n]+\*\*|`[^`\n]+`)/g).map((p, i) =>
    p.startsWith("**") && p.length > 4 ? <strong key={i} className="font-semibold text-ink">{p.slice(2, -2)}</strong>
      : p.startsWith("`") && p.length > 2 ? <code key={i} className="rounded bg-ink/[0.07] px-1 text-[0.92em]">{p.slice(1, -1)}</code>
        : <Fragment key={i}>{p}</Fragment>)}</>;
}

export function Answer({ text }: { text: string }) {
  return <div className="space-y-2">{blocks(text).map((b, i) => b.code
    ? <pre key={i} className="overflow-x-auto rounded-[8px] border border-line bg-panel-2 p-3 text-[12.5px]">{b.text}</pre>
    : <div key={i} className="whitespace-pre-wrap break-words text-ink-2"><Inline text={b.text.replace(/^#{1,4} (.+)$/gm, "**$1**")} /></div>)}</div>;
}

/** What was really done in the CRM. Lookups are left out. */
export function Actions({ list }: { list?: AgentAction[] }) {
  const tr = useT();
  const done = list?.filter((a) => a.writes) ?? [];
  if (!done.length) return null;
  return (
    <ul className="mb-2 space-y-1 text-[12.5px]">
      {done.map((a, i) => (
        <li key={i} className="flex items-start gap-1.5 text-ink-2">
          {a.ok ? <Check size={14} className="mt-0.5 shrink-0 text-emerald-400" aria-hidden /> : <Ban size={14} className="mt-0.5 shrink-0 text-amber-400" aria-hidden />}
          <span className="min-w-0 break-words">{tr(ACTION_LABELS[a.tool] ?? a.tool)}{a.about && <strong className="font-medium text-ink"> · {a.about}</strong>}
            {!a.ok && <span className="text-ink-3"> · {tr("Refused: {0}", tr(refusal(a.error)))}</span>}</span>
        </li>
      ))}
    </ul>
  );
}

export function AskView({ agents, first, live, connectHref = "/connections", worldHref }: {
  agents: AskAgent[]; first: string; live: boolean; connectHref?: string; worldHref: string;
}) {
  const tr = useT();
  const sb = useMemo(() => (live ? supabaseBrowser() : null), [live]);
  const [code, setCode] = useState(first);
  const agent = agents.find((a) => a.code === code) ?? agents[0];
  const [thread, setThread] = useState<AgentPrompt[] | null>(live ? null : []);
  const [connections, setConnections] = useState<AiConnection[]>([]);
  const [via, setVia] = useState("");
  const [text, setText] = useState("");
  const [sending, setSending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const end = useRef<HTMLDivElement>(null);
  const current = useRef(code);
  current.current = code;

  const refresh = useCallback(async () => {
    if (!sb) return;
    try {
      const rows = await loadPrompts(sb, code);
      if (current.current === code) setThread(rows);
    } catch (e) { setError((e as Error).message); }
  }, [sb, code]);

  useEffect(() => { if (live) setThread(null); setError(null); void refresh(); }, [refresh, live]);
  useEffect(() => {
    if (!sb) return;
    const load = () => loadConnections(sb).then((c) => {
      setConnections(c);
      // keep the choice while it still exists; otherwise the default, or the bot itself when nothing is connected
      setVia((v) => (v && (v === "chat" || c.some((x) => x.id === v)) ? v : c.find((x) => x.is_default && usable(x))?.id ?? c.find((x) => usable(x))?.id ?? "chat"));
    }).catch((e) => setError(e.message));
    void load();
    const id = setInterval(load, 30_000);
    return () => clearInterval(id);
  }, [sb]);

  const waiting = !!thread?.some(isWaiting);
  const slow = !!thread?.every((p) => !isWaiting(p) || p.route === "chat");
  useEffect(() => {
    if (!waiting) return;
    const id = setInterval(refresh, slow ? 10_000 : 1500);
    return () => clearInterval(id);
  }, [waiting, slow, refresh]);
  useEffect(() => { end.current?.scrollIntoView({ block: "nearest" }); }, [thread?.length, waiting]);

  // Claude is not in team chat, so that route is not offered there
  const canChat = agent.code !== "claude";
  const route = via === "chat" && !canChat ? connections.find((c) => usable(c))?.id ?? "" : via;

  async function send(question: string) {
    const q = question.trim();
    if (!sb || !q || sending) return;
    if (!route) { setError(tr("Connect an AI first.")); return; }
    setSending(true); setError(null);
    const to = agent.code;
    try {
      const row = await askAgent(sb, to, q, route, "crm");
      setText("");
      if (current.current === to) setThread((t) => [...(t ?? []), row]);
    } catch (e) { setError((e as Error).message); } finally { setSending(false); }
  }

  return (
    <div className="flex flex-1 flex-col md:min-h-0 md:flex-row">
      <nav aria-label={tr("Agents")} className="flex gap-1 overflow-x-auto border-b border-line px-4 py-2 md:w-60 md:shrink-0 md:flex-col md:border-b-0 md:border-r md:px-3 md:py-4">
        {agents.map((a) => (
          <button key={a.code} onClick={() => setCode(a.code)} aria-pressed={a.code === agent.code}
            className={clsx("flex h-11 shrink-0 items-center gap-2.5 rounded-[8px] px-2 text-left transition-colors", a.code === agent.code ? "bg-panel-3" : "hover:bg-panel-2")}>
            <AgentAvatar agent={a} size={24} />
            <span className="min-w-0 leading-tight">
              <span className="block truncate text-[13px] font-medium">{a.name}</span>
              <span className="hidden truncate text-[11px] text-ink-3 md:block">{tr(a.title)}</span>
            </span>
          </button>
        ))}
      </nav>

      <section className="flex min-w-0 flex-1 flex-col p-4 md:p-6" aria-label={tr("Conversation with {0}", agent.name)}>
        <div className="mx-auto flex w-full max-w-[820px] flex-1 flex-col">
          <div className="flex-1 space-y-5 pb-4" aria-live="polite">
            {thread === null ? <div className="flex justify-center py-16 text-ink-3"><Loader2 className="animate-spin" size={18} aria-label={tr("Loading")} /></div>
              : thread.length === 0 ? (
                <div className="card">
                  <Empty title={tr("Ask {0} anything", agent.name)} icon={<Bot size={16} />}>
                    {tr("{0} answers as {1}, sees the CRM right now and can do its own part of the work in it. Nothing is sent to anyone outside, and only Marvin approves.", agent.name, tr(agent.title).toLowerCase())}
                  </Empty>
                  <div className="flex flex-wrap justify-center gap-2 px-4 pb-6">
                    {[...(FIRST_JOBS[agent.code] ? [FIRST_JOBS[agent.code]] : []), ...IDEAS[agent.team]].map((q) => <button key={q} className="btn" disabled={!live || sending} onClick={() => send(tr(q))}>{tr(q)}</button>)}
                  </div>
                </div>) : thread.map((p) => (
                <div key={p.id} className="space-y-3">
                  <div className="ml-auto w-fit max-w-[85%] whitespace-pre-wrap break-words rounded-[14px] rounded-br-[4px] bg-accent/15 px-3.5 py-2.5">{p.prompt}</div>
                  <div className="flex items-start gap-3">
                    <AgentAvatar agent={agent} size={26} />
                    <div className="min-w-0 flex-1">
                      <Actions list={p.actions} />
                      {p.status === "done" ? <Answer text={p.answer ?? ""} />
                        : p.status === "error" ? (
                          <div role="alert" className="rounded-[8px] border border-rose-400/20 bg-rose-400/10 px-3 py-2.5 text-[13px] text-rose-300">
                            {tr(p.error ?? "")}
                            <button className="btn-ghost ml-2 h-6 gap-1 px-1.5" onClick={() => send(p.prompt)} disabled={sending}><RotateCcw size={12} />{" "}{tr("Ask again")}</button>
                          </div>) : isWaiting(p)
                          ? <div className="flex items-center gap-2 text-ink-3"><Loader2 size={14} className="animate-spin" />{p.route === "chat" ? tr("Posted in team chat. {0} answers there…", agent.name) : (p.actions?.length ? tr("{0} is working…", agent.name) : tr("{0} is thinking…", agent.name))}</div>
                          : <div className="text-ink-3">{tr("No reply came back.")}</div>}
                      <div className="mt-1.5 flex flex-wrap items-center gap-x-2 text-[11px] text-ink-3">
                        <span>{relTime(p.created_at, tr.lang)}</span>
                        {p.route === "chat" ? <span>{tr("· team chat")}</span> : p.model && <span>· {p.model}</span>}
                        {p.source === "world" && <span className="inline-flex items-center gap-1">· <Box size={11} />{" "}{tr("asked in 3D World")}</span>}
                      </div>
                    </div>
                  </div>
                </div>
              ))}
            <div ref={end} />
          </div>

          <form className="card sticky bottom-[calc(64px+env(safe-area-inset-bottom))] p-2.5 md:bottom-3" onSubmit={(e) => { e.preventDefault(); void send(text); }}>
            <label htmlFor="ask" className="sr-only">{tr("Message {0}", agent.name)}</label>
            <textarea id="ask" value={text} onChange={(e) => setText(e.target.value)} rows={2} maxLength={8000} disabled={!live}
              placeholder={live ? tr("Message {0}…", agent.name) : tr("Demo mode: sign in to the live CRM to talk to the agents")}
              onKeyDown={(e) => { if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) { e.preventDefault(); void send(text); } }}
              className="w-full resize-none bg-transparent px-1.5 py-1 text-[16px] outline-none focus-visible:outline-none placeholder:text-ink-3 md:text-[14px]" />
            <div className="flex items-center gap-2">
              <label className="sr-only" htmlFor="via">{tr("Answer with")}</label>
              <select id="via" value={route} onChange={(e) => setVia(e.target.value)} disabled={!live} className="input h-8 w-auto min-w-0 max-w-[60%] text-[12.5px]">
                {!route && <option value="">{tr("Nothing connected")}</option>}
                {connections.map((c) => <option key={c.id} value={c.id} disabled={!usable(c)}>{tr(c.label)}{c.model ? ` · ${c.model}` : ""}{usable(c) ? "" : tr(" (bridge is off)")}</option>)}
                {canChat && <option value="chat">{tr("{0} in team chat (the whole team sees it)", agent.name)}</option>}
              </select>
              <Link href={connectHref} className="btn-ghost h-8 shrink-0 gap-1.5 px-2" title={tr("AI connections")} aria-label={tr("AI connections")}><Plug size={14} /></Link>
              <a href={worldHref} target="_blank" rel="noopener" className="btn-ghost hidden h-8 shrink-0 gap-1.5 px-2 sm:inline-flex"><Box size={14} />{" "}{tr("3D World")}</a>
              <button className="btn-primary ml-auto h-8 w-8 shrink-0 justify-center px-0" disabled={!live || sending || !text.trim()} aria-label={tr("Send")}>
                {sending ? <Loader2 size={15} className="animate-spin" /> : <ArrowUp size={15} />}
              </button>
            </div>
            {error && <p role="alert" className="mt-2 px-1 text-[12.5px] text-rose-300">{tr(error)}</p>}
          </form>
        </div>
      </section>
    </div>
  );
}
