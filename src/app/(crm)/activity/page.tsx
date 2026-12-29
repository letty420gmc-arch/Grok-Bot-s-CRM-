import { getT, pageTitle } from "@/i18n/server";
import clsx from "clsx";
import { Activity } from "lucide-react";
import Link from "next/link";
import { ActivityFeed } from "@/components/activity-feed";
import { AgentAvatar, PageHeader } from "@/components/ui";
import { ACTION_LABEL } from "@/lib/constants";
import { worldLink } from "@/lib/supabase/env";
import { Box } from "lucide-react";
import { getTables } from "@/lib/data";

export const generateMetadata = pageTitle("Activity log");

export default async function ActivityPage({ searchParams }: { searchParams: Promise<{ agent?: string; action?: string; limit?: string }> }) {
  const tr = await getT();
  const sp = await searchParams;
  const t = await getTables("activity_log", "agents");
  const limit = Math.min(Number(sp.limit) || 100, 1500);
  const rows = t.activity_log.filter((a) => (!sp.agent || a.agent_code === sp.agent) && (!sp.action || a.action === sp.action));
  const actions = [...new Set(t.activity_log.map((a) => a.action))].sort();
  const href = (patch: Record<string, string | undefined>) => ({ query: Object.fromEntries(Object.entries({ ...sp, ...patch }).filter(([, v]) => v)) });

  return (
    <div>
      <PageHeader title={tr("Activity log")} icon={<Activity size={18} className="text-ink-3" />}
        subtitle={tr("{0} events · append-only — every agent call writes here and cannot be edited", rows.length)}
        actions={<a href={worldLink("agency", sp.agent, undefined, tr.lang)} target="_blank" rel="noopener" className="btn-ghost h-8" data-testid="world-link-page">
          <Box size={14} /> {sp.agent ? tr("Watch {0} in 3D", t.agents.find((a) => a.code === sp.agent)?.name ?? sp.agent) : tr("Watch the squad in 3D")}</a>} />
      <div className="flex flex-wrap items-center gap-1.5 border-b border-line px-4 py-2.5 md:px-8">
        <Link href={href({ agent: undefined })} className={clsx("btn-ghost h-7", !sp.agent && "bg-panel-3 text-ink")}>{tr("Everyone")}</Link>
        {t.agents.map((a) => (
          <Link key={a.code} href={href({ agent: a.code })} className={clsx("btn-ghost h-7", sp.agent === a.code && "bg-panel-3 text-ink")}>
            <AgentAvatar agent={a} size={16} /> {a.name}
          </Link>
        ))}
        <form className="ml-auto" action="/activity">
          {sp.agent && <input type="hidden" name="agent" value={sp.agent} />}
          <select name="action" defaultValue={sp.action ?? ""} className="input w-auto" aria-label={tr("Filter by action")}>
            <option value="">{tr("All actions")}</option>
            {actions.map((a) => <option key={a} value={a}>{tr(ACTION_LABEL[a] ?? a.replace(/_/g, " "))}</option>)}
          </select>
          <button className="btn ml-1.5 h-8">{tr("Apply")}</button>
        </form>
      </div>
      <div className="p-4 md:p-8">
        <div className="card py-1"><ActivityFeed items={rows.slice(0, limit)} agents={t.agents} /></div>
        {rows.length > limit && (
          <div className="mt-3 text-center"><Link href={href({ limit: String(limit + 200) })} className="btn">{tr("Load more")}</Link></div>)}
      </div>
    </div>
  );
}
