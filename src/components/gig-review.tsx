"use client";

import { useT } from "#i18n";
import { useState, useTransition } from "react";
import { reviewGigProposal } from "@/app/actions";

export function GigReview({ gigId }: { gigId: string }) {
  const tr = useT();
  const [note, setNote] = useState("");
  const [err, setErr] = useState<string | null>(null);
  const [pending, start] = useTransition();
  const act = (approve: boolean) => start(async () => {
    const r = await reviewGigProposal(gigId, approve, note);
    setErr(r.ok ? null : r.error);
    if (r.ok) setNote("");
  });
  return (
    <div className="mt-3 flex flex-wrap items-center gap-2">
      <input className="input min-w-[200px] flex-1" placeholder={tr("Note for the Bidder (required to send back)…")}
        value={note} onChange={(e) => setNote(e.target.value)} />
      <button className="btn-primary" disabled={pending} onClick={() => act(true)}>{tr("Approve")}</button>
      <button className="btn" disabled={pending || !note.trim()} onClick={() => act(false)}>{tr("Send back")}</button>
      {err && <div className="w-full rounded-lg bg-rose-400/10 px-3 py-2 text-[12px] text-rose-300">{tr(err)}</div>}
    </div>
  );
}
