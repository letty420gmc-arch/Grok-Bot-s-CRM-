import { getT, pageTitle } from "@/i18n/server";
import { AlertTriangle, ArrowRight } from "lucide-react";
import Link from "next/link";
import { EscalationActions } from "@/components/escalation-actions";
import { AgentAvatar, Empty, PageHeader, StatusChip, Tabs } from "@/components/ui";
import { getMe, getTables } from "@/lib/data";
import { dateTime, relTime } from "@/lib/format";
import type { Escalation } from "@/lib/types";
import { ADMINS } from "@/lib/types";

export const generateMetadata = pageTitle("Escalations");

const SEV = { urgent: 0, high: 1, medium: 2, low: 3 } as const;

export default async function EscalationsPage({ searchParams }: { searchParams: Promise<{ tab?: string }> }) {
  const tr = await getT();
  const { tab = "open" } = await searchParams;
  const me = await getMe();
  const t = await getTables("escalations", "agents", "leads", "companies", "projects");
  const agent = new Map(t.agents.map((a) => [a.code, a]));
  const company = new Map(t.companies.map((c) => [c.id, c]));
  const lead = new Map(t.leads.map((l) => [l.id, l]));
  const project = new Map(t.projects.map((p) => [p.id, p]));
  const canAct = !me?.demo && ADMINS.includes(me?.code ?? "");

  const groups: Record<string, Escalation[]> = {
    owner: t.escalations.filter((e) => e.status === "with_marvin"),
    open: t.escalations.filter((e) => e.status === "open" || e.status === "in_review"),
    closed: t.escalations.filter((e) => e.status === "resolved" || e.status === "dismissed"),
  };
  const list = (tab === "closed" ? groups.closed : tab === "owner" ? groups.owner : [...groups.owner, ...groups.open])
    .sort((a, b) => SEV[a.severity] - SEV[b.severity] || b.created_at.localeCompare(a.created_at));

  return (
    <div>
      <PageHeader title={tr("Escalations")} icon={<AlertTriangle size={18} className="text-ink-3" />}
        subtitle={tr("Agent → Top G → Marvin. Top G double-checks and only passes to Marvin what needs his decision.")} />
      <Tabs active={tab} tabs={[
        { key: "open", label: tr("Open"), href: "/escalations?tab=open", count: groups.open.length + groups.owner.length },
        { key: "owner", label: tr("Waiting on Marvin"), href: "/escalations?tab=owner", count: groups.owner.length },
        { key: "closed", label: tr("Resolved"), href: "/escalations?tab=closed", count: groups.closed.length },
      ]} />
      <div className="grid gap-3 p-4 md:p-8">
        {list.length === 0 && <div className="card"><Empty title={tr("Nothing here")} icon={<AlertTriangle />}>{tr("No escalations in this view.")}</Empty></div>}
        {list.map((e) => {
          const l = e.lead_id ? lead.get(e.lead_id) : null;
          const p = e.project_id ? project.get(e.project_id) : null;
          return (
            <article key={e.id} className="card p-4">
              <div className="flex flex-wrap items-center gap-2">
                <span className="text-[12px] tabular-nums text-ink-3">E-{e.ref}</span>
                <span className="font-semibold">{e.title}</span>
                <StatusChip status={e.severity} />
                <StatusChip status={e.status} />
                <span className="ml-auto text-[12px] text-ink-3" title={dateTime(e.created_at, tr.lang)}>{relTime(e.created_at, tr.lang)}</span>
              </div>
              {/* chain */}
              <div className="mt-2 flex flex-wrap items-center gap-1.5 text-[12px] text-ink-3">
                <AgentAvatar agent={agent.get(e.raised_by)} withName />
                <ArrowRight size={12} />
                <AgentAvatar agent={agent.get("top_g")} withName />
                {(e.status === "with_marvin" || e.resolved_by === "marvin") && <><ArrowRight size={12} /><AgentAvatar agent={agent.get("marvin")} withName /></>}
                {l && <> · <Link href={`/leads/${l.id}`} className="text-ink-2 hover:text-accent-2">{company.get(l.company_id)?.name}</Link></>}
                {p && <> · <Link href={`/projects/${p.id}`} className="text-ink-2 hover:text-accent-2">P-{p.ref}</Link></>}
              </div>
              {e.detail && <p className="mt-2 text-ink-2">{e.detail}</p>}
              {e.proposed_action && <p className="mt-2 text-[12px]"><span className="text-ink-3">{tr("Proposed:")}</span> {e.proposed_action}</p>}
              {e.top_g_notes && <p className="mt-2 rounded-lg bg-violet-400/[0.07] px-3 py-2 text-[12px] text-violet-200">{tr("Top G: {0}", e.top_g_notes)}</p>}
              {e.resolution_notes && (
                <p className="mt-2 rounded-lg bg-emerald-400/[0.07] px-3 py-2 text-[12px] text-emerald-200">
                  {tr("Resolution ({0}, {1}): {2}", agent.get(e.resolved_by ?? "top_g")?.name, relTime(e.resolved_at, tr.lang), e.resolution_notes)}
                </p>)}
              {canAct && !["resolved", "dismissed"].includes(e.status) && <EscalationActions id={e.id} status={e.status} me={me!.code} />}
            </article>
          );
        })}
      </div>
    </div>
  );
}
