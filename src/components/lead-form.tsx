"use client";

import { useT } from "#i18n";
import clsx from "clsx";
import { AlertTriangle, Ban, Check } from "lucide-react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useState, useTransition } from "react";
import { checkDuplicates, createLead, type NewLeadInput } from "@/app/actions";
import { BUDGET_BANDS, CHANNELS } from "@/lib/constants";
import { DOMAIN_LABEL, PROBLEM_LABEL } from "@/lib/quality";

type Opt = { code: string; name: string };
type Dup = { lead_id: string; code: string; business: string; stage: string; matched_on: string[] };

/** Client-side mirror of the server duplicate check (used in demo mode). */
type Existing = { id: string; code: string; name: string; stage: string; email: string | null; phone: string | null };

const norm = (s: string) => s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/[^a-z0-9]/g, "");
const phoneTail = (s: string) => { const d = s.replace(/\D/g, ""); return d.length >= 7 ? d.slice(-8) : ""; };
/** Mirrors public.excluded_lead_reason(): Santa Cruz de la Sierra / Bolivia leads are never stored. */
const excludedRegion = (city?: string, country?: string, street?: string, phone?: string, market?: string) => {
  const c = norm(city ?? "");
  const ctry = (country ?? "").trim().toLowerCase();
  const addr = `${city ?? ""} ${street ?? ""}`.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
  return ["bo", "bol", "bolivia"].includes(ctry) || (market ?? "").toUpperCase() === "BO"
    || /^\s*(\+|00)\s*591/.test(phone ?? "")
    || /santa\s*cruz\s*de\s*la\s*sierra/.test(addr) || (/santa\s*cruz/.test(addr) && /bolivia/.test(addr))
    || /\bscz\b/.test(addr) || (c === "santacruz" && ctry === "");
};

export function LeadForm({ markets, services, existing, demo }: { markets: Opt[]; services: Opt[]; existing: Existing[]; demo: boolean }) {
  const tr = useT();
  const router = useRouter();
  const [f, setF] = useState<NewLeadInput>({ business: "", market: "US", service_interest: [], budget_band: "unknown", languages: [], channel: "whatsapp", domain_status: "UNVERIFIED" });
  const outOfRegion = excludedRegion(f.city, f.country, f.street, f.phone, f.market);
  const [dups, setDups] = useState<Dup[]>([]);
  const [dnc, setDnc] = useState<{ kind: string; value: string; reason: string }[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [created, setCreated] = useState<{ id: string; code: string } | null>(null);
  const [pending, start] = useTransition();
  const set = <K extends keyof NewLeadInput>(k: K, v: NewLeadInput[K]) => setF((x) => ({ ...x, [k]: v }));

  // Duplicate + do-not-contact check as you type (debounced)
  useEffect(() => {
    const id = setTimeout(async () => {
      if (!f.business && !f.email && !f.phone && !f.website && !f.instagram) { setDups([]); setDnc([]); return; }
      if (demo) {
        const b = norm(f.business), p = phoneTail(f.phone ?? ""), e = (f.email ?? "").trim().toLowerCase();
        setDups(existing.flatMap((x) => {
          const m: string[] = [];
          const xn = norm(x.name);
          if (b && xn === b) m.push("business name");
          else if (b.length >= 6 && (xn.includes(b) || b.includes(xn))) m.push("similar name");
          if (e && x.email?.toLowerCase() === e) m.push("email");
          if (p && x.phone && phoneTail(x.phone) === p) m.push("phone");
          return m.length ? [{ lead_id: x.id, code: x.code, business: x.name, stage: x.stage, matched_on: m }] : [];
        }));
        return;
      }
      const r = await checkDuplicates({ business: f.business, email: f.email, phone: f.phone, website: f.website, instagram: f.instagram, street: f.street, city: f.city });
      if (r.ok) { setDups(r.data.duplicates as Dup[]); setDnc(r.data.dnc as typeof dnc); }
    }, 350);
    return () => clearTimeout(id);
  }, [f.business, f.email, f.phone, f.website, f.instagram, f.street, f.city, demo, existing]);

  const submit = (force = false) => start(async () => {
    setError(null);
    const r = await createLead({ ...f, force });
    if (!r.ok) { setError(r.error); return; }
    if (r.data.status === "created") { setCreated({ id: r.data.lead_id!, code: r.data.code! }); router.refresh(); return; }
    if (r.data.status === "duplicate") setDups((r.data.matches ?? []) as Dup[]);
    if (r.data.status === "excluded_region") { setError(tr("Santa Cruz de la Sierra / Bolivia leads are never stored in the CRM. Marvin handles them.")); return; }
    setError(r.data.message ?? r.data.status);
  });

  const toggle = (k: "service_interest" | "languages", v: string) =>
    set(k, f[k].includes(v) ? f[k].filter((x) => x !== v) : [...f[k], v]);

  if (created) {
    return (
      <div className="card mx-auto mt-8 max-w-md p-6 text-center">
        <div className="mx-auto mb-3 flex size-10 items-center justify-center rounded-full bg-emerald-400/15 text-emerald-300"><Check /></div>
        <div className="font-semibold">{tr("{0} created", created.code)}</div>
        <p className="mt-1 text-ink-3">{f.hold ? tr("Stored as held: it can't be drafted until it's released.") : tr("Logged in the activity feed. Jordan will screen it next.")}</p>
        <div className="mt-4 flex justify-center gap-2">
          <Link href={`/leads/${created.id}`} className="btn-primary">{tr("Open lead")}</Link>
          <button className="btn" onClick={() => { setCreated(null); setF({ ...f, business: "", contact_name: "", email: "", phone: "", website: "", instagram: "" }); }}>{tr("Add another")}</button>
        </div>
      </div>
    );
  }

  const input = (k: keyof NewLeadInput, label: string, props: React.InputHTMLAttributes<HTMLInputElement> = {}) => (
    <div>
      <label className="label" htmlFor={k}>{label}</label>
      <input id={k} className="input" value={(f[k] as string) ?? ""} onChange={(e) => set(k, e.target.value as never)} {...props} />
    </div>
  );

  return (
    <form className="grid gap-4 p-4 md:p-8 xl:grid-cols-[1fr_340px]" onSubmit={(e) => { e.preventDefault(); submit(false); }}>
      <div className="grid gap-4">
        <section className="card p-4">
          <div className="card-t mb-3">{tr("Business & contact")}</div>
          <div className="grid gap-3 sm:grid-cols-2">
            {input("business", tr("Business name *"), { required: true, autoFocus: true, placeholder: "Café Altura" })}
            {input("contact_name", tr("Contact name"))}
            {input("email", tr("Email"), { type: "email" })}
            {input("phone", tr("Phone / WhatsApp"), { placeholder: "+1 646 …" })}
            {input("website", tr("Website"), { placeholder: "example.com" })}
            {input("instagram", tr("Instagram"), { placeholder: "@handle" })}
            {input("industry", tr("Industry"), { placeholder: tr("Dental, Restaurant…") })}
            {input("street", tr("Street address"), { placeholder: "Av. América 455" })}
            {input("city", tr("City"))}
            {input("region", tr("Region / department"))}
            {input("postcode", tr("Postcode"))}
            {input("country", tr("Country"), { placeholder: "BO" })}
            <div>
              <label className="label" htmlFor="market">{tr("Market (pricing)")}</label>
              <select id="market" className="input" value={f.market} onChange={(e) => set("market", e.target.value)}>
                {markets.map((m) => <option key={m.code} value={m.code}>{m.code} · {m.name}</option>)}
              </select>
            </div>
          </div>
        </section>

        <section className="card p-4">
          <div className="card-t mb-3">{tr("Qualification")}</div>
          <label className="label">{tr("Service interest")}</label>
          <div className="mb-4 flex flex-wrap gap-1.5">
            {services.map((s) => (
              <button type="button" key={s.code} onClick={() => toggle("service_interest", s.code)}
                className={clsx("h-7 rounded-md border px-2 text-[12px]", f.service_interest.includes(s.code) ? "border-accent/60 bg-accent/15 text-accent-2" : "border-line-2 text-ink-2 hover:bg-panel-2")}>
                {s.name}
              </button>
            ))}
          </div>
          <div className="grid gap-3 sm:grid-cols-3">
            <div>
              <label className="label" htmlFor="budget">{tr("Budget band")}</label>
              <select id="budget" className="input" value={f.budget_band} onChange={(e) => set("budget_band", e.target.value)}>
                {BUDGET_BANDS.map((b) => <option key={b} value={b}>{tr(b)}</option>)}
              </select>
            </div>
            <div>
              <label className="label" htmlFor="channel">{tr("Channel")}</label>
              <select id="channel" className="input" value={f.channel} onChange={(e) => set("channel", e.target.value)}>
                {CHANNELS.map((c) => <option key={c} value={c}>{tr(c.replace(/_/g, " "))}</option>)}
              </select>
            </div>
            {input("timeline", tr("Timeline"), { placeholder: tr("Before high season") })}
            {input("source", tr("Source"), { placeholder: "Google Maps" })}
            {input("portfolio_case", tr("Matching case study"))}
            <div>
              <label className="label">{tr("Languages")}</label>
              <div className="flex gap-1.5">
                {["es", "en", "pt", "fr"].map((l) => (
                  <button type="button" key={l} onClick={() => toggle("languages", l)}
                    className={clsx("h-8 rounded-md border px-2.5 text-[12px] uppercase", f.languages.includes(l) ? "border-accent/60 bg-accent/15 text-accent-2" : "border-line-2 text-ink-2")}>{l}</button>
                ))}
              </div>
            </div>
          </div>
          <label className="label mt-3" htmlFor="notes">{tr("Notes")}</label>
          <textarea id="notes" rows={3} className="input h-auto py-2" value={f.notes ?? ""} onChange={(e) => set("notes", e.target.value)} />
        </section>

        <section className="card p-4">
          <div className="card-t mb-3">{tr("Evidence & status")}</div>
          <div className="grid gap-3 sm:grid-cols-2">
            <div>
              <label className="label" htmlFor="domain_status">{tr("Domain status")}</label>
              <select id="domain_status" className="input" value={f.domain_status} onChange={(e) => set("domain_status", e.target.value)}>
                {Object.entries(DOMAIN_LABEL).map(([v, l]) => <option key={v} value={v}>{tr(l)}</option>)}
              </select>
            </div>
            <div>
              <label className="label" htmlFor="website_problem_type">{tr("Website problem")}</label>
              <select id="website_problem_type" className="input" value={f.website_problem_type ?? ""} onChange={(e) => set("website_problem_type", e.target.value)}>
                <option value="">—</option>
                {Object.entries(PROBLEM_LABEL).map(([v, l]) => <option key={v} value={v}>{tr(l)}</option>)}
              </select>
            </div>
            {input("domain_proof_url", f.domain_status === "VERIFIED" ? tr("Domain proof URL *") : tr("Domain proof URL"), { type: "url", placeholder: "https://…", required: f.domain_status === "VERIFIED" })}
            {input("source_key", tr("Source key"), { placeholder: "P527-428" })}
          </div>
          <label className="mt-4 flex items-center gap-2.5 text-[14px]">
            <input type="checkbox" className="size-5 accent-[var(--color-accent)]" checked={!!f.hold} onChange={(e) => set("hold", e.target.checked)} />
            {tr("Store as")}{" "}<b>{tr("held")}</b>{" "}{tr("(unverified or parked — never drafted until released)")}
          </label>
          {f.hold && <div className="mt-2">{input("hold_reason", tr("Hold reason *"), { required: true, placeholder: tr("Domain unconfirmed; listing says temporarily closed") })}</div>}
        </section>
      </div>

      <aside className="grid content-start gap-3 xl:sticky xl:top-4">
        <section className="card p-4">
          <div className="card-t mb-2">{tr("Duplicate & do-not-contact check")}</div>
          {dnc.length > 0 && (
            <div className="mb-2 rounded-lg bg-rose-400/10 p-3 text-[12px] text-rose-300">
              <div className="flex items-center gap-1.5 font-medium"><Ban size={13} />{" "}{tr("On the do-not-contact list")}</div>
              {dnc.map((d, i) => <div key={i} className="mt-1">{tr(d.kind)}: {d.value} — {d.reason}</div>)}
            </div>)}
          {dups.length > 0 ? (
            <div className="rounded-lg bg-amber-400/10 p-3 text-[12px] text-amber-200">
              <div className="flex items-center gap-1.5 font-medium"><AlertTriangle size={13} />{" "}{tr("Possible duplicate{0}", dups.length > 1 && "s")}</div>
              {dups.map((d) => (
                <Link key={d.lead_id} href={`/leads/${d.lead_id}`} className="mt-1.5 block hover:underline">
                  {d.code} · {d.business} <span className="text-amber-200/70">{tr("({0}) — matched on {1}", tr(d.stage.replace(/_/g, " ")), d.matched_on.map((x) => tr(x)).join(", "))}</span>
                </Link>
              ))}
            </div>) : dnc.length === 0 && (
            <div className="flex items-center gap-1.5 text-[12px] text-ink-3"><Check size={13} className="text-emerald-300" />{" "}{tr("No duplicates found so far")}</div>)}
        </section>
        {outOfRegion && <div className="rounded-[8px] bg-rose-400/10 px-3 py-2.5 text-[12.5px] text-rose-300">{tr("Santa Cruz de la Sierra / Bolivia leads are never stored in the CRM. Marvin handles them.")}</div>}
        {error && <div className="rounded-lg bg-rose-400/10 px-3 py-2 text-[12px] text-rose-300">{tr(error)}</div>}
        <div className="flex gap-2">
          <button className="btn-primary flex-1 justify-center" disabled={pending || !f.business || dnc.length > 0 || outOfRegion}>{pending ? tr("Creating…") : f.hold ? tr("Create held lead") : tr("Create lead")}</button>
          {dups.length > 0 && <button type="button" className="btn" disabled={pending || dnc.length > 0 || outOfRegion} onClick={() => submit(true)}>{tr("Create anyway")}</button>}
        </div>
        <p className="text-[11px] text-ink-3">{tr("Calls")}{" "}<code className="text-ink-2">create_lead</code>{" "}{tr("— the same RPC Hunter uses — so it is checked and logged identically.")}</p>
      </aside>
    </form>
  );
}
