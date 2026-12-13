// TypeScript mirror of public.quote_deal() for the live Deal Builder preview.
// The database function is the source of truth: saving a deal re-quotes there.
// Both follow the quote builder on marvzstudio.com/#pricing (pricing.js).
import type { Addon, Bonus, CarePlan, Market, Package, PackagePrice } from "./types";

export type PaymentPlan = "50_50" | "40_30_30";
export interface QuoteInput {
  packageCode: string | null;
  addons: { code: string; qty: number }[];
  market: string;
  paymentPlan: PaymentPlan;
  rush: boolean;
  carePlan: string | null;
}
export interface QuoteLine { kind: "package" | "addon" | "care_plan"; code: string; name: string; qty: number; unit: number; monthly: number; total: number }
export interface Quote {
  currency: string; lines: QuoteLine[]; subtotal: number; rushFee: number; total: number; monthly: number;
  totalUsd: number; monthlyUsd: number; schedule: { label: string; percent: number; amount: number }[];
  included: string[]; notCharged: string[]; weeks: [number | null, number | null] | null;
  monthlyFromMonth: number | null; valueIfSeparate: number | null; savingsPercent: number | null; bonusValue: number | null;
}
export interface Catalogue { markets: Market[]; packages: Package[]; prices: PackagePrice[]; addons: Addon[]; carePlans: CarePlan[]; bonuses?: Bonus[] }

export const BASE_SITE_USD = 1900;
export const PRICING_URL = "https://marvzstudio.com/#pricing";
export const PORTFOLIO_URL = "https://marvzstudio.com";
export const caseStudyUrl = (slug: string) => `https://marvzstudio.com/work/${slug}/`;

/** The site's clean prices: one-time from 300 end in 90, monthly ones in 9 (pricing.js nice()). */
export function nicePrice(v: number, monthly = false) {
  if (v <= 0) return 0;
  if (v < 100) return Math.max(9, Math.round(v / 10) * 10 - 1);
  if (v < 1000) return monthly || v < 300 ? Math.round(v / 10) * 10 - 1 : Math.round(v / 50) * 50 - 10;
  if (v < 10000) return Math.round(v / 100) * 100 - 10;
  return Math.round(v / 1000) * 1000 - 100;
}

export function marketPrice(usd: number, market: Market, monthly = false) {
  if (!usd) return 0;
  if (market.code === "US") return Number(usd);
  return nicePrice(Number(usd) * Number(market.factor), monthly);
}

export function quote(input: QuoteInput, cat: Catalogue, rushPercent = 25): Quote {
  const m = cat.markets.find((x) => x.code === input.market) ?? cat.markets[0];
  const lines: QuoteLine[] = [];
  let sub = 0, subUsd = 0, mon = 0, monUsd = 0;
  const included: string[] = [], notCharged: string[] = [];
  let weeks: Quote["weeks"] = null, monthlyFromMonth: number | null = null;
  let valueIfSeparate: number | null = null, savingsPercent: number | null = null, bonusValue: number | null = null;

  const pk = cat.packages.find((p) => p.code === input.packageCode);
  const items = pk?.items ?? {};
  if (pk) {
    const local = Number(cat.prices.find((p) => p.package_code === pk.code && p.market_code === m.code)?.price ?? marketPrice(pk.price_usd, m));
    lines.push({ kind: "package", code: pk.code, name: pk.name, qty: 1, unit: local, monthly: 0, total: local });
    sub += local; subUsd += Number(pk.price_usd);
    weeks = [pk.weeks_min, pk.weeks_max];
    let value = marketPrice(BASE_SITE_USD, m);
    for (const ad of [...cat.addons].sort((a, b) => a.sort - b.sort)) {
      const q = items[ad.code];
      if (!q) continue;
      included.push(`${q > 1 ? `${q}× ` : ""}${ad.name}`);
      value += marketPrice(ad.price_usd, m) * q;
      if (Number(ad.monthly_usd) > 0) { mon += marketPrice(ad.monthly_usd, m, true); monUsd += Number(ad.monthly_usd); }
    }
    if (pk.included_care_months) {
      const cp = cat.carePlans.find((c) => c.code === pk.included_care_plan);
      included.push(`${pk.included_care_months} ${pk.included_care_months === 1 ? "month" : "months"} of ${cp?.name ?? "care"} included`);
      if (cp) value += marketPrice(cp.monthly_usd, m, true) * pk.included_care_months;
    }
    if (pk.ai_usage_months) {
      included.push(`${pk.ai_usage_months} months of AI usage included`);
      value += marketPrice(cat.addons.find((a) => a.code === "ai_assistant")?.monthly_usd ?? 0, m, true) * pk.ai_usage_months;
    }
    let bv = 0;
    for (const code of pk.bonuses ?? []) {
      const b = cat.bonuses?.find((x) => x.code === code);
      if (!b) continue;
      included.push(`Bonus: ${b.name}`);
      bv += marketPrice(b.value_usd, m);
    }
    if (Object.keys(items).length) { valueIfSeparate = value; savingsPercent = Math.round((1 - local / value) * 100); }
    bonusValue = bv || null;
    monthlyFromMonth = Math.max(pk.included_care_months, pk.ai_usage_months) + 1;
  }
  for (const a of input.addons) {
    const ad = cat.addons.find((x) => x.code === a.code);
    if (!ad) continue;
    if (items[ad.code] && !ad.per_unit) { notCharged.push(ad.name); continue; }
    const qty = ad.per_unit ? Math.max(1, a.qty || 1) : 1;
    const unit = marketPrice(ad.price_usd, m);
    const mu = marketPrice(ad.monthly_usd, m, true);
    lines.push({ kind: "addon", code: ad.code, name: ad.name, qty, unit, monthly: mu * qty, total: unit * qty });
    sub += unit * qty; subUsd += Number(ad.price_usd) * qty;
    mon += mu * qty; monUsd += Number(ad.monthly_usd) * qty;
  }
  const careCode = input.carePlan ?? (pk?.included_care_months ? pk.included_care_plan : null);
  const cp = cat.carePlans.find((c) => c.code === careCode);
  if (cp) {
    const mu = marketPrice(cp.monthly_usd, m, true);
    lines.push({ kind: "care_plan", code: cp.code, name: cp.name, qty: 1, unit: 0, monthly: mu, total: 0 });
    mon += mu; monUsd += Number(cp.monthly_usd);
  }
  const rushFee = input.rush ? Math.round((sub * rushPercent) / 100) : 0;
  const rushUsd = input.rush ? Math.round((subUsd * rushPercent) / 100) : 0;
  const total = sub + rushFee;
  const split = input.paymentPlan === "40_30_30" ? [40, 30, 30] : [50, 50];
  const labels = input.paymentPlan === "40_30_30" ? ["Kickoff deposit", "Design approval", "Launch"] : ["Kickoff deposit", "Launch"];
  let acc = 0;
  const schedule = split.map((p, i) => {
    const amount = i === split.length - 1 ? Math.round((total - acc) * 100) / 100 : Math.round(total * p) / 100;
    acc += amount;
    return { label: labels[i], percent: p, amount };
  });
  return { currency: m.currency, lines, subtotal: sub, rushFee, total, monthly: mon, totalUsd: subUsd + rushUsd, monthlyUsd: monUsd,
    schedule, included, notCharged, weeks, monthlyFromMonth, valueIfSeparate, savingsPercent, bonusValue };
}
