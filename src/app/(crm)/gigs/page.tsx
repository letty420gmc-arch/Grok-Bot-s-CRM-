import { getT, pageTitle } from "@/i18n/server";
import { Box, Briefcase, ExternalLink } from "lucide-react";
import { worldLink } from "@/lib/supabase/env";
import { ActivityFeed } from "@/components/activity-feed";
import { GigReview } from "@/components/gig-review";
import { AgentAvatar, Chip, Empty, PageHeader, Stat } from "@/components/ui";
import { getGigs, getMe, getStyleWarnings } from "@/lib/data";
import { StyleWarnings } from "@/components/style-warnings";
import { money, relTime } from "@/lib/format";
import type { Gig, GigStage } from "@/lib/types";

export const generateMetadata = pageTitle("Gigs");

const COLUMNS: { stage: GigStage; label: string }[] = [
  { stage: "found", label: "Found" },
  { stage: "qualified", label: "Qualified" },
  { stage: "proposal_ready", label: "Awaiting Marvin" },
  { stage: "approved", label: "Approved" },
  { stage: "applied", label: "Applied" },
  { stage: "interviewing", label: "Interviewing" },
  { stage: "won", label: "Won" },
];

const CATEGORY: Record<Gig["category"], string> = {
  web_design: "Web design", ai_automation: "AI automation", ai_services: "AI services", other: "Other",
};

function budget(g: Gig) {
  if (g.budget_min == null && g.budget_max == null) return g.budget_type === "unknown" ? "Budget n/a" : g.budget_type;
  const lo = g.budget_min != null ? money(g.budget_min, g.currency) : null;
  const hi = g.budget_max != null ? money(g.budget_max, g.currency) : null;
  const range = lo && hi && lo !== hi ? `${lo}–${hi}` : (lo ?? hi);
  return g.budget_type === "hourly" ? `${range}/h` : range;
}

export default async function GigsPage({ searchParams }: { searchParams: Promise<{ agent?: string }> }) {
  const tr = await getT();
  const sp = await searchParams;
  const me = await getMe();
  const { gigs, agents, activity } = await getGigs();
  const gigAgents = agents.filter((a) => a.team === "gigs");
  const isMarvin = !me?.demo && me?.code === "marvin";
  const by = (s: GigStage) => gigs.filter((g) => g.stage === s);
  const awaiting = by("proposal_ready");
  const style = await getStyleWarnings(Object.fromEntries(awaiting.map((g) => [g.id, g.proposal])));
  const won = by("won");
  const applied = gigs.filter((g) => ["applied", "interviewing", "won", "lost"].includes(g.stage));
  const winRate = applied.length ? Math.round((won.length / applied.length) * 100) : null;
  const feed = sp.agent ? activity.filter((a) => a.agent_code === sp.agent) : activity;

  return (
    <div>
      <PageHeader title={tr("Gig pipeline")} eyebrow={tr("Gigs team")} icon={<Briefcase size={18} className="text-ink-3" />}
        subtitle={tr("Scout finds jobs → Qualifier scores fit → Bidder writes the proposal → Marvin approves → Bidder applies")}
        actions={<a href={worldLink("gigs", sp.agent, undefined, tr.lang)} target="_blank" rel="noopener" className="btn-ghost h-8" data-testid="world-link-page">
          <Box size={14} />{" "}{tr("Watch the gigs team in 3D")}</a>} />
      <div className="grid gap-4 p-4 md:p-8">
        <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
          <Stat label={tr("Open gigs")} value={gigs.filter((g) => !["won", "lost", "passed"].includes(g.stage)).length} hint={tr("{0} total", gigs.length)} />
          <Stat label={tr("Awaiting Marvin")} value={awaiting.length} tone={awaiting.length ? "warn" : undefined} />
          <Stat label={tr("Applied")} value={applied.length} />
          <Stat label={tr("Won")} value={won.length} tone={won.length ? "good" : undefined}
            hint={winRate != null ? tr("{0}% win rate · {1}", winRate, money(won.reduce((s, g) => s + Number(g.won_amount ?? 0), 0))) : undefined} />
        </div>

        <section className="card p-4">
          <h2 className="mb-3 text-[14px] font-semibold">{tr("Proposals awaiting Marvin")}</h2>
          {awaiting.length === 0 ? <Empty title={tr("Nothing to review")}>{tr("The Bidder's proposals land here.")}</Empty> : (
            <div className="grid gap-4">
              {awaiting.map((g) => (
                <article key={g.id} className="rounded-xl border border-line p-3">
                  <div className="flex flex-wrap items-center gap-2 text-[13px]">
                    <span className="font-mono text-ink-3">{tr("GIG-{0}", g.ref)}</span>
                    <span className="font-medium">{g.title}</span>
                    <Chip>{g.platform}</Chip><Chip>{tr(CATEGORY[g.category])}</Chip>
                    {g.fit_score != null && <Chip tone={g.fit_score >= 70 ? "green" : "amber"}>{tr("fit {0}", g.fit_score)}</Chip>}
                    {g.url && <a href={g.url} target="_blank" rel="noreferrer" className="ml-auto inline-flex items-center gap-1 text-ink-3 hover:text-ink">{tr("Job")}{" "}<ExternalLink size={12} /></a>}
                  </div>
                  <div className="mt-1 text-[12px] text-ink-3">
                    {tr("Budget {0} · Bid {1}{2}{3}", tr(budget(g) ?? ""), g.bid_amount != null ? `${money(g.bid_amount, g.currency)}${g.bid_type === "hourly" ? "/h" : ""}` : "—", g.client_name && ` · ${g.client_name}`, g.fit_notes && ` · ${g.fit_notes}`)}
                  </div>
                  <pre className="mt-2 whitespace-pre-wrap rounded-lg bg-panel-2 p-3 font-sans text-[13px] leading-relaxed text-ink-2">{g.proposal}</pre>
                  <StyleWarnings items={style[g.id]} />
                  {isMarvin ? <GigReview gigId={g.id} /> : <div className="mt-2 text-[12px] text-ink-3">{tr("Only Marvin can approve or send back proposals.")}</div>}
                </article>
              ))}
            </div>)}
        </section>

        <section className="card overflow-x-auto p-4">
          <h2 className="mb-3 text-[14px] font-semibold">{tr("Board")}</h2>
          {gigs.length === 0 ? <Empty title={tr("No gigs yet")}>{tr("The Scout adds jobs with create_gigs_bulk; the coordinator can import past ones.")}</Empty> : (
            <div className="grid min-w-[980px] grid-cols-7 gap-3">
              {COLUMNS.map((c) => (
                <div key={c.stage}>
                  <div className="eyebrow mb-2 flex justify-between"><span>{tr(c.label)}</span><span>{by(c.stage).length}</span></div>
                  <ul className="grid gap-2">
                    {by(c.stage).slice(0, 50).map((g) => (
                      <li key={g.id} className="rounded-lg border border-line bg-panel-2 p-2 text-[12px]">
                        <div className="font-medium leading-snug text-ink">{g.url ? <a href={g.url} target="_blank" rel="noreferrer" className="hover:underline">{g.title}</a> : g.title}</div>
                        <div className="mt-1 text-ink-3">{tr("GIG-{0} · {1} · {2}", g.ref, g.platform, tr(budget(g) ?? ""))}</div>
                        <div className="text-ink-3">{g.fit_score != null && tr("fit {0} · ", g.fit_score)}{relTime(g.stage_changed_at, tr.lang)}</div>
                      </li>
                    ))}
                  </ul>
                </div>
              ))}
            </div>)}
          {gigs.some((g) => g.stage === "lost" || g.stage === "passed") && (
            <div className="mt-3 text-[12px] text-ink-3">{tr("{0} lost · {1} passed (not shown)", by("lost").length, by("passed").length)}</div>)}
        </section>

        <div className="grid gap-4 lg:grid-cols-[1fr_2fr]">
          <section className="card p-4">
            <h2 className="mb-3 text-[14px] font-semibold">{tr("Gig agents")}</h2>
            <ul className="grid gap-2">
              {gigAgents.map((a) => (
                <li key={a.code} className="flex items-center gap-2 text-[13px]">
                  <AgentAvatar agent={a} size={22} />
                  <span className="flex-1"><span className="block">{a.name}</span><span className="block text-[11px] text-ink-3">{tr(a.title)}</span></span>
                  <span className="text-[11px] text-ink-3">{tr("{0} actions", activity.filter((x) => x.agent_code === a.code).length)}</span>
                </li>
              ))}
            </ul>
          </section>
          <section className="card p-4">
            <h2 className="mb-3 text-[14px] font-semibold">{tr("Gig activity{0}", sp.agent && ` · ${sp.agent}`)}</h2>
            <ActivityFeed items={feed.slice(0, 80)} agents={agents} compact />
          </section>
        </div>
      </div>
    </div>
  );
}
