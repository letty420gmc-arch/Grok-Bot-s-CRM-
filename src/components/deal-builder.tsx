"use client";

import { useT } from "#i18n";
import clsx from "clsx";
import { Minus, Plus, Zap } from "lucide-react";
import Link from "next/link";
import { useMemo, useState, useTransition } from "react";
import { createDeal } from "@/app/actions";
import { money } from "@/lib/format";
import { marketPrice, quote, type Catalogue, type PaymentPlan } from "@/lib/quote";

type LeadOpt = { id: string; label: string; market: string | null; interest: string[] };

export function DealBuilder({ cat, leads, initialLead, demo, rushPercent, capacity }: {
  cat: Catalogue; leads: LeadOpt[]; initialLead: string | null; demo: boolean; rushPercent: number;
  capacity: { used: number; limit: number };
}) {
  const tr = useT();
  const startLead = leads.find((l) => l.id === initialLead);
  const [leadId, setLeadId] = useState(startLead?.id ?? "");
  const [market, setMarket] = useState(startLead?.market ?? "US");
  const [pkg, setPkg] = useState<string | null>(startLead?.interest.find((s) => cat.packages.some((p) => p.code === s)) ?? "full_house");
  const [addons, setAddons] = useState<Record<string, number>>(() =>
    Object.fromEntries((startLead?.interest ?? []).filter((s) => cat.addons.some((a) => a.code === s)).map((s) => [s, 1])));
  const [plan, setPlan] = useState<PaymentPlan>("50_50");
  const [rush, setRush] = useState(false);
  const [care, setCare] = useState<string | null>(null);
  const [result, setResult] = useState<{ ok: boolean; text: string; dealId?: string } | null>(null);
  const [pending, start] = useTransition();

  const m = cat.markets.find((x) => x.code === market) ?? cat.markets[0];
  const q = useMemo(() => quote({
    packageCode: pkg, addons: Object.entries(addons).map(([code, qty]) => ({ code, qty })), market, paymentPlan: plan, rush, carePlan: care,
  }, cat, rushPercent), [pkg, addons, market, plan, rush, care, cat, rushPercent]);
  const fmt = (n: number) => money(n, q.currency);

  const pickLead = (id: string) => {
    setLeadId(id);
    const l = leads.find((x) => x.id === id);
    if (!l) return;
    if (l.market) setMarket(l.market);
    const p = l.interest.find((s) => cat.packages.some((x) => x.code === s));
    if (p) setPkg(p);
    setAddons(Object.fromEntries(l.interest.filter((s) => cat.addons.some((a) => a.code === s)).map((s) => [s, 1])));
  };

  const save = () => start(async () => {
    const r = await createDeal({
      leadId, packageCode: pkg, addons: Object.entries(addons).map(([code, qty]) => ({ code, qty })), market,
      paymentPlan: plan, rush, carePlan: care,
    });
    setResult(r.ok ? { ok: true, text: tr("Saved {0} — quoted by the database from the catalogue.", r.data.deal_ref), dealId: r.data.deal_id } : { ok: false, text: r.error });
  });

  return (
    <div className="grid grid-cols-[minmax(0,1fr)] gap-4 p-4 md:p-8 xl:grid-cols-[minmax(0,1fr)_380px]">
      <div className="grid grid-cols-[minmax(0,1fr)] content-start gap-4">
        <section className="card p-4">
          <div className="grid grid-cols-[minmax(0,1fr)] gap-3 sm:grid-cols-[minmax(0,1fr)_auto]">
            <div>
              <label className="label" htmlFor="lead">{tr("Lead")}</label>
              <select id="lead" className="input" value={leadId} onChange={(e) => pickLead(e.target.value)}>
                <option value="">{tr("— Quote without a lead (preview only) —")}</option>
                {leads.map((l) => <option key={l.id} value={l.id}>{tr(l.label)}</option>)}
              </select>
            </div>
            <div>
              <div className="label" id="market-label">{tr("Market")}</div>
              <div className="segmented" role="radiogroup" aria-labelledby="market-label">
                {cat.markets.map((x) => (
                  <button key={x.code} onClick={() => setMarket(x.code)} role="radio" aria-checked={x.code === market}
                    data-active={x.code === market} className="segment px-3">{x.code}</button>
                ))}
              </div>
            </div>
          </div>
        </section>

        <section className="card p-4">
          <div className="card-t mb-3">{tr("Package")}</div>
          <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-5">
            {[...cat.packages.sort((a, b) => a.sort - b.sort), null].map((p) => {
              const price = p ? (cat.prices.find((x) => x.package_code === p.code && x.market_code === market)?.price ?? marketPrice(p.price_usd, m)) : 0;
              const active = (p?.code ?? null) === pkg;
              return (
                <button key={p?.code ?? "none"} onClick={() => setPkg(p?.code ?? null)} aria-pressed={active}
                  className={clsx("rounded-[10px] border p-3.5 text-left transition-[background-color,box-shadow,transform] active:scale-[0.98]",
                    active ? "border-accent bg-accent/10 shadow-[0_0_0_3px_color-mix(in_oklab,var(--color-accent)_25%,transparent)]" : "border-line bg-panel-2 hover:bg-panel-3")}>
                  <div className="font-semibold">{p?.name ?? tr("Add-ons only")}</div>
                  <div className="mt-0.5 text-[15px] tabular-nums text-ink-2">{p ? fmt(Number(price)) : "—"}</div>
                  {p && <div className="mt-0.5 text-[12px] text-ink-3">{tr("{0}–{1} wks{2}", p.weeks_min, p.weeks_max, p.included_care_months ? tr(" · {0}mo care", p.included_care_months) : "")}</div>}
                </button>
              );
            })}
          </div>
        </section>

        <section className="card p-4">
          <div className="card-t mb-3">{tr("Add-ons")}</div>
          <div className="grid gap-1.5 sm:grid-cols-2 lg:grid-cols-3">
            {cat.addons.sort((a, b) => a.sort - b.sort).map((a) => {
              const qty = addons[a.code] ?? 0;
              return (
                <div key={a.code} className={clsx("flex items-center gap-2 rounded-[8px] border px-3 py-2.5 transition-colors", qty ? "border-accent/60 bg-accent/10" : "border-line bg-panel-2 hover:bg-panel-3")}>
                  <button className="min-w-0 flex-1 text-left" aria-pressed={qty > 0} onClick={() => setAddons((x) => { const n = { ...x }; if (n[a.code]) delete n[a.code]; else n[a.code] = 1; return n; })}>
                    <div className="truncate text-[14px]">{a.name}</div>
                    <div className="text-[12px] tabular-nums text-ink-3">
                      {a.price_usd ? fmt(marketPrice(a.price_usd, m)) : ""}{a.monthly_usd ? tr("{0}{1}/mo", a.price_usd ? " + " : "", fmt(marketPrice(a.monthly_usd, m))) : ""}{a.per_unit && ` / ${tr(a.unit_label ?? "")}`}
                    </div>
                  </button>
                  {a.per_unit && qty > 0 && (
                    <div className="flex items-center gap-1">
                      <button className="btn-ghost h-8 w-8 px-0" onClick={() => setAddons((x) => ({ ...x, [a.code]: Math.max(1, qty - 1) }))} aria-label={tr("Fewer {0}", a.name)}><Minus size={14} /></button>
                      <span className="w-4 text-center tabular-nums">{qty}</span>
                      <button className="btn-ghost h-8 w-8 px-0" onClick={() => setAddons((x) => ({ ...x, [a.code]: qty + 1 }))} aria-label={tr("More {0}", a.name)}><Plus size={14} /></button>
                    </div>)}
                </div>
              );
            })}
          </div>
        </section>

        <section className="card grid grid-cols-[minmax(0,1fr)] gap-4 p-4 sm:grid-cols-3">
          <div>
            <div className="label" id="plan-label">{tr("Payment plan")}</div>
            <div className="segmented w-full" role="radiogroup" aria-labelledby="plan-label">
              {(["50_50", "40_30_30"] as const).map((p) => (
                <button key={p} onClick={() => setPlan(p)} role="radio" aria-checked={plan === p} data-active={plan === p}
                  className="segment flex-1 justify-center">{p.replace(/_/g, "/")}</button>
              ))}
            </div>
          </div>
          <div>
            <div className="label">{tr("Delivery")}</div>
            <button onClick={() => setRush(!rush)} aria-pressed={rush} className={clsx("flex h-9 w-full items-center justify-center gap-1.5 rounded-[8px] border text-[13px] font-medium transition-colors", rush ? "border-amber-400/60 bg-amber-400/15 text-amber-300" : "border-line bg-panel-2 text-ink-2 hover:bg-panel-3")}>
              <Zap size={13} />{" "}{tr("Rush (+{0}%) {1}", rushPercent, rush ? tr("on") : tr("off"))}
            </button>
          </div>
          <div>
            <div className="label">{tr("Care plan after launch")}</div>
            <select className="input" value={care ?? ""} onChange={(e) => setCare(e.target.value || null)}>
              <option value="">{tr("Included plan only")}</option>
              {cat.carePlans.map((c) => <option key={c.code} value={c.code}>{tr("{0} · {1}/mo", c.name, fmt(marketPrice(c.monthly_usd, m)))}</option>)}
            </select>
          </div>
        </section>
      </div>

      {/* Quote summary */}
      <aside className="card h-fit xl:sticky xl:top-4">
        <div className="card-h"><span className="card-t">{tr("Quote · {0}", q.currency)}</span>{q.weeks && <span className="text-[12px] text-ink-3">{tr("{0}–{1} weeks{2}", q.weeks[0], q.weeks[1], rush && tr(" (rushed)"))}</span>}</div>
        <ul className="divide-y divide-line/60">
          {q.lines.map((l) => (
            <li key={l.kind + l.code} className="flex items-baseline gap-2 px-4 py-2">
              <span className="min-w-0 flex-1 truncate">{l.name}{l.qty > 1 && <span className="text-ink-3"> × {l.qty}</span>}</span>
              {l.monthly > 0 && <span className="text-[12px] tabular-nums text-ink-3">{tr("{0}/mo", fmt(l.monthly))}</span>}
              <span className="w-[86px] text-right tabular-nums">{l.total ? fmt(l.total) : "—"}</span>
            </li>
          ))}
          {q.lines.length === 0 && <li className="px-4 py-6 text-center text-ink-3">{tr("Pick a package or add-ons")}</li>}
          {rush && <li className="flex px-4 py-2 text-amber-300"><span className="flex-1">{tr("Rush +{0}%", rushPercent)}</span><span className="tabular-nums">{fmt(q.rushFee)}</span></li>}
        </ul>
        <div className="border-t border-line px-4 py-3">
          <div className="flex items-baseline justify-between"><span className="text-ink-2">{tr("One-off total")}</span><span data-testid="quote-total" className="text-[26px] font-semibold tracking-[-0.03em] tabular-nums">{fmt(q.total)}</span></div>
          {q.monthly > 0 && <div className="flex justify-between text-ink-2"><span>{tr("Recurring{0}", q.monthlyFromMonth && q.monthlyFromMonth > 1 ? tr(" · from month {0}", q.monthlyFromMonth) : "")}</span><span className="tabular-nums">{tr("{0}/mo", fmt(q.monthly))}</span></div>}
          {q.valueIfSeparate != null && <div className="flex justify-between text-[12px] text-ink-3"><span>{tr("Bought separately · save {0}%", q.savingsPercent)}</span><span className="tabular-nums line-through">{fmt(q.valueIfSeparate)}</span></div>}
          {q.currency !== "USD" && <div className="flex justify-between text-[12px] text-ink-3"><span>{tr("USD equivalent")}</span><span className="tabular-nums">{money(q.totalUsd)}</span></div>}
          {q.included.length > 0 && <div className="mt-2 text-[12px] text-emerald-300">{tr("Included: {0}", q.included.join(" · "))}</div>}
          {q.notCharged.length > 0 && <div className="mt-1 text-[12px] text-ink-3">{tr("Not charged (already in the package): {0}", q.notCharged.join(", "))}</div>}
        </div>
        <div className="border-t border-line px-4 py-3">
          <div className="card-t mb-2">{tr("Payment milestones")}</div>
          {q.schedule.map((s, i) => (
            <div key={i} className="flex items-center gap-2 py-1">
              <span className="flex size-6 items-center justify-center rounded-full bg-accent/15 text-[11px] font-semibold tabular-nums text-accent">{i + 1}</span>
              <span className="flex-1">{tr(s.label)}</span>
              <span className="text-[12px] text-ink-3">{s.percent}%</span>
              <span className="w-[86px] text-right tabular-nums">{fmt(s.amount)}</span>
            </div>
          ))}
        </div>
        <div className="border-t border-line px-4 py-3 text-[11px] text-ink-3">
          {tr("Prices exclude tax and processor fees. Capacity this month: {0}/{1} slots", capacity.used, capacity.limit)}{capacity.used >= capacity.limit && <span className="text-rose-300">{" "}{tr("— full, schedule for next month")}</span>}.
        </div>
        <div className="border-t border-line p-3">
          <button className="btn-primary w-full justify-center" disabled={!leadId || pending || demo || q.lines.length === 0} onClick={save}>
            {demo ? tr("Connect Supabase to save deals") : !leadId ? tr("Pick a lead to save") : pending ? tr("Saving…") : tr("Save deal (create_deal)")}
          </button>
          {result && (
            <div className={clsx("mt-2 rounded-lg px-3 py-2 text-[12px]", result.ok ? "bg-emerald-400/10 text-emerald-300" : "bg-rose-400/10 text-rose-300")}>
              {tr(result.text)} {result.ok && <Link className="underline" href={`/leads/${leadId}?tab=deals`}>{tr("Open")}</Link>}
            </div>)}
        </div>
      </aside>
    </div>
  );
}
