"use client";

import { useT } from "#i18n";
import { KeyRound, Loader2 } from "lucide-react";
import Link from "next/link";
import { useMemo, useState } from "react";
import { CopyButton } from "@/components/connections-view";
import { AgentAvatar, Chip } from "@/components/ui";
import { callFunction } from "@/lib/ask";
import { relTime } from "@/lib/format";
import { supabaseBrowser } from "@/lib/supabase/client";

export type Login = {
  code: string; name: string; title: string; kind: "ai" | "human"; team: string; color: string; active: boolean;
  email: string | null; last_sign_in_at: string | null; can_reset: boolean;
};

export function LoginsView({ logins, me, live }: { logins: Login[]; me: string; live: boolean }) {
  const tr = useT();
  const sb = useMemo(() => (live ? supabaseBrowser() : null), [live]);
  const [asking, setAsking] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [fresh, setFresh] = useState<{ code: string; password: string } | null>(null);
  const [error, setError] = useState<{ code: string; text: string } | null>(null);

  async function reset(code: string) {
    if (!sb) return;
    setBusy(true); setError(null); setFresh(null);
    try { setFresh({ code, password: (await callFunction<{ password: string }>(sb, "squad-logins", { agent: code })).password }); setAsking(null); }
    catch (e) { setError({ code, text: (e as Error).message }); }
    setBusy(false);
  }

  return (
    <ul className="card divide-y divide-line">
      {logins.map((l) => (
        <li key={l.code} className="px-4 py-3">
          <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
            <AgentAvatar agent={l} size={28} />
            <div className="min-w-[140px] leading-tight">
              <div className="font-medium">{l.name}{l.code === me && <span className="text-ink-3">{" "}{tr("(you)")}</span>}</div>
              <div className="text-[12px] text-ink-3">{l.title}</div>
            </div>
            <div className="flex min-w-0 flex-1 basis-[220px] items-center gap-1">
              {l.email ? <><span className="min-w-0 break-all font-mono text-[12.5px]">{l.email}</span><CopyButton text={l.email} /></> : <span className="text-ink-3">{tr("no login yet")}</span>}
            </div>
            {!l.active && <Chip tone="red">{tr("switched off")}</Chip>}
            <span className="text-[12px] text-ink-3">{l.last_sign_in_at ? tr("signed in {0}", relTime(l.last_sign_in_at, tr.lang)) : tr("never signed in")}</span>
            {l.code === me ? <Link href="/auth/reset" className="btn h-8 gap-1.5"><KeyRound size={13} />{" "}{tr("Change my password")}</Link>
              : l.can_reset && l.email ? <button className="btn h-8 gap-1.5" disabled={!live || busy} onClick={() => { setAsking(l.code); setError(null); }}><KeyRound size={13} />{" "}{tr("New password")}</button>
                : <span className="text-[12px] text-ink-3">{l.kind === "human" ? tr("only they can change it") : ""}</span>}
          </div>
          {asking === l.code && (
            <div className="mt-3 rounded-[8px] border border-amber-400/25 bg-amber-400/10 p-3 text-[13px]">
              <p>{tr("{0}'s current password stops working at once. If the {1} bot is running, put the new password in its settings or it can't sign in again.", l.name, l.name)}</p>
              <div className="mt-2.5 flex gap-2">
                <button className="btn-primary h-8" disabled={busy} onClick={() => reset(l.code)}>{busy && <Loader2 size={13} className="animate-spin" />}{" "}{tr("Make a new password")}</button>
                <button className="btn-ghost h-8" disabled={busy} onClick={() => setAsking(null)}>{tr("Cancel")}</button>
              </div>
            </div>)}
          {fresh?.code === l.code && (
            <div className="mt-3 rounded-[8px] border border-emerald-400/25 bg-emerald-400/10 p-3 text-[13px]">
              <div className="flex flex-wrap items-center gap-2"><code className="select-all break-all text-[14px]" data-testid="new-password">{fresh.password}</code><CopyButton text={fresh.password} /></div>
              <p className="mt-1.5 text-ink-2">{tr("Shown once. Save it in your password manager now.")}</p>
            </div>)}
          {error?.code === l.code && <p role="alert" className="mt-2 text-[12.5px] text-rose-300">{tr(error.text)}</p>}
        </li>
      ))}
    </ul>
  );
}
