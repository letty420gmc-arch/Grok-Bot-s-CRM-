import { describe, expect, it } from "vitest";
import demo from "../demo/data.json";
import { quote, type Catalogue } from "../quote";
import type { Tables } from "../types";

// The demo fixtures are exported from the seeded database, so this is the real catalogue.
const t = demo as unknown as Tables;
const cat: Catalogue = {
  markets: t.markets, packages: t.catalogue_packages, prices: t.catalogue_package_prices,
  addons: t.catalogue_addons, carePlans: t.catalogue_care_plans, bonuses: t.catalogue_bonuses,
};

// Same cases and numbers as supabase/tests/10_permissions.sql (public.quote_deal),
// so the live Deal Builder preview can't drift from what the database saves.
describe("quote() matches public.quote_deal()", () => {
  it("site prices per market (supabase/tests/95_site_pricing.sql)", () => {
    const one = (pk: string | null, market: string, addons: { code: string; qty: number }[] = []) =>
      quote({ packageCode: pk, addons, market, paymentPlan: "50_50", rush: false, carePlan: null }, cat).total;
    expect(one("presence", "CA")).toBe(3900);
    expect(one("full_house", "UK")).toBe(4900);
    expect(one("flagship", "EU")).toBe(10900);
    expect(one("flagship", "AU")).toBe(17900);
    expect(one(null, "CA", [{ code: "online_store", qty: 1 }])).toBe(2590);
    expect(one(null, "EU", [{ code: "review_booster", qty: 1 }])).toBe(340);
    const f = quote({ packageCode: "flagship", addons: [], market: "US", paymentPlan: "40_30_30", rush: false, carePlan: null }, cat);
    expect(f.monthly).toBe(249 + 69);
    expect(f.monthlyFromMonth).toBe(7);
    expect(f.bonusValue).toBe(1650);
  });

  it("US full house + add-ons, 40/30/30, rush", () => {
    const q = quote({ packageCode: "full_house", addons: [{ code: "booking_deposits", qty: 1 }, { code: "extra_page", qty: 2 }],
      market: "US", paymentPlan: "40_30_30", rush: true, carePlan: null }, cat);
    // Booking is already in Full House, so it isn't charged again (as on marvzstudio.com).
    expect(q.subtotal).toBe(6280);
    expect(q.rushFee).toBe(1570);
    expect(q.total).toBe(7850);
    expect(q.schedule.map((s) => s.amount)).toEqual([3140, 2355, 2355]);
    expect(q.notCharged).toHaveLength(1);
    expect(q.schedule.reduce((a, s) => a + s.amount, 0)).toBe(q.total);
  });

  it("MX presence + AI assistant + basic care, in pesos", () => {
    const q = quote({ packageCode: "presence", addons: [{ code: "ai_assistant", qty: 1 }], market: "MX",
      paymentPlan: "50_50", rush: false, carePlan: "basic" }, cat);
    expect(q.currency).toBe("MXN");
    expect(q.total).toBe(24900 + 10900);
    expect(q.monthly).toBe(569 + 1090);
  });

  it("ignores codes that are not in the catalogue", () => {
    const q = quote({ packageCode: "mega_package", addons: [{ code: "free_logo", qty: 1 }], market: "US",
      paymentPlan: "50_50", rush: false, carePlan: null }, cat);
    expect(q.lines).toHaveLength(0);
    expect(q.total).toBe(0);
  });
});
