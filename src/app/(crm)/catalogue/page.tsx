import { getT, pageTitle } from "@/i18n/server";
import clsx from "clsx";
import { ExternalLink, Gift, Lock, Package } from "lucide-react";
import Link from "next/link";
import { Chip, PageHeader } from "@/components/ui";
import { getTables } from "@/lib/data";
import { money } from "@/lib/format";
import { caseStudyUrl, marketPrice, PRICING_URL, quote } from "@/lib/quote";

export const generateMetadata = pageTitle("Catalogue");

export default async function CataloguePage({ searchParams }: { searchParams: Promise<{ market?: string }> }) {
  const tr = await getT();
  const { market: mk = "US" } = await searchParams;
  const t = await getTables("markets", "catalogue_packages", "catalogue_package_prices", "catalogue_addons", "catalogue_care_plans", "catalogue_terms", "catalogue_bonuses");
  const markets = t.markets.sort((a, b) => a.sort - b.sort);
  const m = markets.find((x) => x.code === mk) ?? markets[0];
  const term = (k: string) => t.catalogue_terms.find((x) => x.key === k)?.value as Record<string, number> | undefined;
  const fmt = (n: number) => money(n, m.currency);
  const cat = { markets, packages: t.catalogue_packages, prices: t.catalogue_package_prices, addons: t.catalogue_addons,
    carePlans: t.catalogue_care_plans, bonuses: t.catalogue_bonuses };

  return (
    <div>
      <PageHeader title={tr("Price catalogue")} icon={<Package size={18} className="text-ink-3" />}
        subtitle={<span className="inline-flex flex-wrap items-center gap-1.5"><Lock size={12} />{" "}{tr("Read-only for agents · only Marvin edits (enforced by RLS) · agents quote exclusively from here ·")}
          <a href={`${PRICING_URL.replace("#pricing", "")}?market=${m.code}#pricing`} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 text-accent-2 hover:underline">{tr("matches marvzstudio.com pricing")}{" "}<ExternalLink size={11} /></a></span>} />
      <div className="flex flex-wrap items-center gap-1.5 border-b border-line px-4 py-2.5 md:px-8">
        <span className="mr-1 text-[12px] text-ink-3">{tr("Market")}</span>
        {markets.map((x) => (
          <Link key={x.code} href={`/catalogue?market=${x.code}`} className={clsx("btn-ghost h-7", x.code === m.code && "bg-panel-3 text-ink")}>
            {x.code} <span className="text-[11px] text-ink-3">{x.currency}{x.code !== "US" && ` ×${Number(x.factor)}`}</span>
          </Link>
        ))}
      </div>

      <div className="grid gap-4 p-4 md:p-8">
        <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-4">
          {t.catalogue_packages.sort((a, b) => a.sort - b.sort).map((p) => {
            const local = t.catalogue_package_prices.find((x) => x.package_code === p.code && x.market_code === m.code)?.price ?? marketPrice(p.price_usd, m);
            const qp = quote({ packageCode: p.code, addons: [], market: m.code, paymentPlan: p.payment_plan ?? "50_50", rush: false, carePlan: null }, cat);
            const featured = p.featured ?? p.code === "full_house";
            return (
              <article key={p.code} className={clsx("card flex flex-col p-4", featured && "border-accent/40")}>
                <div className="flex items-center justify-between"><span className="font-semibold">{p.name}</span>{featured && <Chip tone="accent">{tr("most popular")}</Chip>}</div>
                {p.tagline && <p className="mt-1 text-[12.5px] text-ink-2">{p.tagline}</p>}
                <div className="mt-2 text-[24px] font-semibold tracking-tight tabular-nums">{fmt(Number(local))}</div>
                {qp.valueIfSeparate != null && <div className="text-[12px] text-ink-3"><span className="text-emerald-300">{tr("Save {0}%", qp.savingsPercent)}</span> · <s>{fmt(qp.valueIfSeparate)}</s>{" "}{tr("if bought separately")}</div>}
                <div className="text-[12px] text-ink-3">{tr("{0}–{1} weeks · {2}{3}", p.weeks_min, p.weeks_max, p.payment_plan === "40_30_30" ? tr("3 payments (40/30/30)") : tr("2 payments (50/50)"), m.code !== "US" && tr(" · {0} USD", money(p.price_usd)))}</div>
                <ul className="mt-3 space-y-1 text-[12px] text-ink-2">{p.includes.map((i) => <li key={i}>· {i}</li>)}</ul>
                {qp.included.length > 0 && (
                  <details className="mt-2 text-[12px] text-ink-3"><summary className="cursor-pointer">{tr("All {0} things included", qp.included.length)}</summary>
                    <ul className="mt-1 space-y-0.5">{qp.included.map((i) => <li key={i}>↳ {i}</li>)}</ul></details>)}
                {qp.bonusValue && <div className="mt-2 inline-flex items-center gap-1 text-[12px] text-amber-300"><Gift size={12} />{" "}{tr("Free bonuses worth {0}", fmt(qp.bonusValue))}</div>}
                {p.best_for && <p className="mt-2 text-[12px] text-ink-3"><span className="text-ink-2">{tr("Best for")}</span> {p.best_for}</p>}
                <div className="mt-auto flex items-center justify-between pt-3 text-[11px] text-ink-3">
                  <span>{tr("code")}{" "}<code className="text-ink-2">{p.code}</code></span>
                  {p.case_slug && <a href={caseStudyUrl(p.case_slug)} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 hover:text-ink">{tr("case study")}{" "}<ExternalLink size={10} /></a>}
                </div>
              </article>
            );
          })}
        </div>

        <div className="grid gap-4 xl:grid-cols-[1.4fr_1fr]">
          <section className="card overflow-hidden">
            <div className="card-h"><span className="card-t">{tr("Add-ons")}</span><span className="text-[12px] text-ink-3">{tr("{0} items", t.catalogue_addons.length)}</span></div>
            <table className="w-full">
              <thead><tr className="border-b border-line"><th className="th">{tr("Add-on")}</th><th className="th">{tr("Code")}</th><th className="th text-right">{tr("One-off")}</th><th className="th text-right">{tr("Monthly")}</th></tr></thead>
              <tbody>
                {t.catalogue_addons.sort((a, b) => a.sort - b.sort).map((a) => (
                  <tr key={a.code} className="table-row">
                    <td className="td">{a.name}{a.per_unit && <span className="text-ink-3"> / {tr(a.unit_label ?? "")}</span>}{a.popular && <span className="ml-1.5 text-[10px] text-accent-2">{tr("popular")}</span>}
                      {a.description && <div className="text-[11.5px] text-ink-3">{a.description}</div>}</td>
                    <td className="td"><code className="text-[12px] text-ink-3">{a.code}</code></td>
                    <td className="td text-right tabular-nums">{a.price_usd ? fmt(marketPrice(a.price_usd, m)) : "—"}</td>
                    <td className="td text-right tabular-nums text-ink-2">{a.monthly_usd ? tr("{0}/mo", fmt(marketPrice(a.monthly_usd, m, true))) : ""}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </section>

          <div className="grid content-start gap-4">
            <section className="card overflow-hidden">
              <div className="card-h"><span className="card-t">{tr("Care plans")}</span></div>
              {t.catalogue_care_plans.sort((a, b) => a.sort - b.sort).map((c) => (
                <div key={c.code} className="flex items-baseline gap-3 border-b border-line/70 px-4 py-3 last:border-0">
                  <div className="min-w-0 flex-1">
                    <div className="font-medium">{c.name}</div>
                    <div className="text-[12px] text-ink-3">{c.description}</div>
                  </div>
                  <div className="text-right"><div className="font-semibold tabular-nums">{fmt(marketPrice(c.monthly_usd, m, true))}<span className="text-ink-3">{tr("/mo")}</span></div>
                    <div className="text-[11px] text-ink-3">{tr("{0}h included", Number(c.hours_included))}</div></div>
                </div>
              ))}
            </section>
            {t.catalogue_bonuses.length > 0 && (
              <section className="card overflow-hidden">
                <div className="card-h"><span className="card-t">{tr("Bonuses")}</span><span className="text-[12px] text-ink-3">{tr("free with packages, never sold alone")}</span></div>
                {t.catalogue_bonuses.sort((a, b) => a.sort - b.sort).map((b) => (
                  <div key={b.code} className="flex items-baseline gap-3 border-b border-line/70 px-4 py-2.5 last:border-0">
                    <div className="min-w-0 flex-1"><div className="font-medium">{b.name}</div><div className="text-[12px] text-ink-3">{b.description}</div></div>
                    <s className="text-[12px] tabular-nums text-ink-3">{fmt(marketPrice(b.value_usd, m))}</s>
                  </div>
                ))}
              </section>)}
            <section className="card p-4">
              <div className="card-t mb-2">{tr("Terms")}</div>
              <ul className="space-y-1.5 text-ink-2">
                <li>{tr("Payment plans:")}{" "}<span className="text-ink">50/50</span>{" "}{tr("or")}{" "}<span className="text-ink">40/30/30</span></li>
                <li>{tr("Rush delivery:")}{" "}<span className="text-ink">+{term("rush")?.percent ?? 25}%</span>{" "}{tr("on the one-off total")}</li>
                <li>{tr("Capacity:")}{" "}<span className="text-ink">{tr("{0} new projects / month", term("capacity")?.projects_per_month ?? 4)}</span></li>
                <li>{tr("Hourly rate without a care plan:")}{" "}<span className="text-ink">{fmt(marketPrice(term("hourly_rate")?.usd ?? 95, m, true))}/h</span></li>
                <li className="text-ink-3">{tr("Prices exclude tax and payment-processor fees.")}</li>
                <li className="text-ink-3">{tr("Packages use the explicit per-market prices from marvzstudio.com; add-ons and care are USD × factor with the site's clean rounding (…90 one-off, …9 monthly).")}</li>
              </ul>
            </section>
          </div>
        </div>
      </div>
    </div>
  );
}
