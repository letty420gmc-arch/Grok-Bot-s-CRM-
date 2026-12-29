"use client";

import { useT } from "#i18n";
import { useState, useTransition } from "react";
import { updateEscalation } from "@/app/actions";

export function EscalationActions({ id, status, me }: { id: string; status: string; me: string }) {
  const tr = useT();
  const [notes, setNotes] = useState("");
  const [err, setErr] = useState<string | null>(null);
  const [pending, start] = useTransition();
  const act = (a: "review" | "escalate_to_owner" | "resolve" | "dismiss") => start(async () => {
    const r = await updateEscalation(id, a, notes);
    setErr(r.ok ? null : r.error);
    if (r.ok) setNotes("");
  });
  return (
    <div className="mt-3 flex flex-wrap items-center gap-2">
      <input className="input min-w-[200px] flex-1" placeholder={tr("Notes / resolution…")} value={notes} onChange={(e) => setNotes(e.target.value)} />
      {status === "open" && <button className="btn" disabled={pending} onClick={() => act("review")}>{tr("Take it")}</button>}
      {status !== "with_marvin" && me === "top_g" && <button className="btn" disabled={pending} onClick={() => act("escalate_to_owner")}>{tr("Send to Marvin")}</button>}
      <button className="btn-primary" disabled={pending || !notes.trim()} onClick={() => act("resolve")}>{tr("Resolve")}</button>
      <button className="btn-ghost" disabled={pending} onClick={() => act("dismiss")}>{tr("Dismiss")}</button>
      {err && <div className="w-full rounded-lg bg-rose-400/10 px-3 py-2 text-[12px] text-rose-300">{tr(err)}</div>}
    </div>
  );
}
