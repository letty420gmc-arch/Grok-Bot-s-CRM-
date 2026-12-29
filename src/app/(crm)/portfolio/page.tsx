import { getT, pageTitle } from "@/i18n/server";
import clsx from "clsx";
import { ExternalLink, Images } from "lucide-react";
import Link from "next/link";
import { Chip, PageHeader } from "@/components/ui";
import { getTables } from "@/lib/data";
import { caseStudyUrl, PORTFOLIO_URL } from "@/lib/quote";

export const generateMetadata = pageTitle("Portfolio");

// Mirrors the live portfolio on marvzstudio.com. Agents read it with get_portfolio()
// and cite a project's slug in a lead's portfolio_case.
export default async function PortfolioPage({ searchParams }: { searchParams: Promise<{ kind?: string; q?: string }> }) {
  const tr = await getT();
  const { kind, q } = await searchParams;
  const t = await getTables("portfolio_projects");
  const all = t.portfolio_projects.filter((p) => p.active).sort((a, b) => Number(b.case_study) - Number(a.case_study) || a.sort - b.sort);
  const kinds = [...new Set(all.map((p) => p.kind).filter(Boolean))] as string[];
  const needle = q?.toLowerCase().trim();
  const shown = all.filter((p) => (!kind || p.kind === kind) &&
    (!needle || [p.name, p.sector, p.kind, p.tagline, p.description, ...p.tags].join(" ").toLowerCase().includes(needle)));

  return (
    <div>
      <PageHeader title={tr("Portfolio")} icon={<Images size={18} className="text-ink-3" />}
        subtitle={<span className="inline-flex flex-wrap items-center gap-1.5">{tr("{0} live projects from", all.length)}
          <a href={PORTFOLIO_URL} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 text-accent-2 hover:underline">{tr("marvzstudio.com")}{" "}<ExternalLink size={11} /></a>
          {tr("· agents use")}{" "}<code>get_portfolio()</code>{" "}{tr("and put the slug in a lead's case study")}</span>} />
      <form className="flex flex-wrap items-center gap-1.5 border-b border-line px-4 py-2.5 md:px-8">
        <Link href="/portfolio" className={clsx("btn-ghost h-7", !kind && "bg-panel-3 text-ink")}>{tr("All")}</Link>
        {kinds.map((k) => (
          <Link key={k} href={`/portfolio?kind=${encodeURIComponent(k)}`} className={clsx("btn-ghost h-7", kind === k && "bg-panel-3 text-ink")}>{k}</Link>
        ))}
        {kind && <input type="hidden" name="kind" value={kind} />}
        <input name="q" defaultValue={q} placeholder={tr("Search sector, feature…")} className="input ml-auto h-7 w-56" />
      </form>
      <div className="grid gap-3 p-4 md:grid-cols-2 md:p-8 xl:grid-cols-3">
        {shown.map((p) => (
          <article key={p.slug} className={clsx("card flex flex-col p-4", p.case_study && "border-accent/40")}>
            <div className="flex items-start justify-between gap-2">
              <div className="min-w-0"><div className="font-semibold">{p.name}</div><div className="text-[12px] text-ink-3">{p.sector} · {p.kind}</div></div>
              {p.case_study && <Chip tone="accent">{tr("case study")}</Chip>}
            </div>
            {p.tagline && <p className="mt-2 text-ink-2">{p.tagline}</p>}
            {p.description && <p className="mt-1 line-clamp-3 text-[12px] text-ink-3">{p.description}</p>}
            {p.tags.length > 0 && <div className="mt-2 flex flex-wrap gap-1">{p.tags.map((tg) => <span key={tg} className="rounded border border-line px-1.5 text-[11px] text-ink-3">{tg}</span>)}</div>}
            <div className="mt-auto flex items-center gap-3 pt-3 text-[12px]">
              <code className="text-[11px] text-ink-3">{p.slug}</code>
              <span className="flex-1" />
              {p.case_study && <a href={caseStudyUrl(p.slug)} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 text-ink-2 hover:text-ink">{tr("Case study")}{" "}<ExternalLink size={11} /></a>}
              {p.live_url && <a href={p.live_url} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 text-accent-2 hover:underline">{tr("Live site")}{" "}<ExternalLink size={11} /></a>}
            </div>
          </article>
        ))}
        {shown.length === 0 && <p className="text-ink-3">{tr("No projects match.")}</p>}
      </div>
    </div>
  );
}
