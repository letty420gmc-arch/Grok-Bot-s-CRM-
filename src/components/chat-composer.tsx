"use client";
import { useT } from "#i18n";
import { ArrowUp, Loader2 } from "lucide-react";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState, useTransition } from "react";
import { postMessage } from "@/app/actions";

export type ChatAgent = { code: string; name: string; color: string };

/** The message box in team chat. `waiting`: an answer is being written, so look for it every few seconds. */
export function ChatComposer({ channel, name, agents, host, last, waiting }: { channel: string; name: string; agents: ChatAgent[]; host?: string; last: number; waiting: boolean }) {
  const tr = useT();
  const router = useRouter();
  const box = useRef<HTMLTextAreaElement>(null);
  const opened = useRef(false);
  const [text, setText] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [pending, start] = useTransition();

  useEffect(() => {
    if (!waiting) return;
    const id = setInterval(() => { if (document.visibilityState === "visible") router.refresh(); }, 4000);
    return () => clearInterval(id);
  }, [waiting, router]);

  // Open at the newest message and follow new ones, unless you scrolled up to read.
  useEffect(() => {
    const page = document.documentElement, first = !opened.current;
    opened.current = true;
    if (first ? location.hash : page.scrollHeight - page.clientHeight - window.scrollY > 700) return;
    window.scrollTo({ top: page.scrollHeight, behavior: first ? "instant" : "smooth" });
  }, [last]);

  const send = () => {
    const body = text.trim();
    if (!body || pending) return;
    setError(null);
    start(async () => {
      const r = await postMessage(channel, body);
      if (!r.ok) { setError(r.error); return; }
      setText("");
    });
  };
  const mention = (code: string) => {
    setText((t) => `${t}${t && !/\s$/.test(t) ? " " : ""}@${code} `);
    box.current?.focus();
  };

  return (
    <form data-live className="card sticky bottom-[calc(64px+env(safe-area-inset-bottom))] mt-3 p-2.5 md:bottom-3" onSubmit={(e) => { e.preventDefault(); send(); }}>
      <label htmlFor="chat-box" className="sr-only">{tr("Message #{0}", name)}</label>
      <textarea id="chat-box" ref={box} value={text} onChange={(e) => setText(e.target.value)} rows={1} maxLength={4000}
        placeholder={host ? tr("Message #{0}… {1} answers, or name someone with @", name, host) : tr("Message #{0}… Name someone with @", name)}
        onKeyDown={(e) => { if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) { e.preventDefault(); send(); } }}
        className="max-h-40 w-full resize-none [field-sizing:content] bg-transparent px-1.5 py-1 text-[16px] outline-none focus-visible:outline-none placeholder:text-ink-3 md:text-[14px]" />
      <div className="flex items-center gap-2">
        <div className="flex min-w-0 flex-1 gap-1 overflow-x-auto" role="group" aria-label={tr("Name an agent")}>
          {agents.map((a) => (
            <button key={a.code} type="button" onClick={() => mention(a.code)} className="btn-ghost h-7 shrink-0 px-2 text-[12px]" style={{ color: a.color }}>@{a.name}</button>))}
        </div>
        <button className="btn-primary h-8 w-8 shrink-0 justify-center px-0" disabled={pending || !text.trim()} aria-label={tr("Send")}>
          {pending ? <Loader2 size={15} className="animate-spin" /> : <ArrowUp size={15} />}
        </button>
      </div>
      {error && <p role="alert" className="mt-2 px-1 text-[12.5px] text-rose-300">{tr(error)}</p>}
    </form>
  );
}
