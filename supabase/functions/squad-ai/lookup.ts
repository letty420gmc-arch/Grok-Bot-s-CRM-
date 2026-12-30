// Looking up real businesses for the lead finder, without another account or key: the public map (OpenStreetMap)
// and the business's own website.
import type { Tool } from "./providers.ts";

const KINDS: Record<string, string[]> = {
  cafe: ['"amenity"="cafe"'], restaurant: ['"amenity"="restaurant"'], bar: ['"amenity"~"^(bar|pub)$"'], bakery: ['"shop"~"^(bakery|pastry)$"'],
  hotel: ['"tourism"~"^(hotel|guest_house|motel)$"'], gym: ['"leisure"="fitness_centre"'], hair_salon: ['"shop"="hairdresser"'],
  beauty_salon: ['"shop"="beauty"'], dentist: ['"amenity"="dentist"', '"healthcare"="dentist"'], clinic: ['"amenity"~"^(clinic|doctors)$"'],
  veterinarian: ['"amenity"="veterinary"'], lawyer: ['"office"="lawyer"'], accountant: ['"office"="accountant"'], real_estate: ['"office"="estate_agent"'],
  car_repair: ['"shop"="car_repair"'], clothes_shop: ['"shop"="clothes"'], florist: ['"shop"="florist"'], jeweler: ['"shop"="jewelry"'],
  furniture_shop: ['"shop"="furniture"'], builder: ['"craft"~"^(builder|carpenter|roofer|plumber|electrician|painter)$"'], photographer: ['"craft"="photographer"', '"shop"="photo"'],
};
const UA = { "user-agent": "squad-crm/1.0" };
const s = (v: unknown, max = 200) => (typeof v === "string" ? v.trim().slice(0, max) : "");

export const LOOKUP_TOOLS: Tool[] = [
  { name: "find_businesses", description: "Find real businesses in a city on the public map (OpenStreetMap), with whatever address, phone, email and website the map has. No website on the map does not prove there is none: say so in the notes. Give source_url as evidence when you save one.",
    parameters: { type: "object", additionalProperties: false, required: ["kind", "city"], properties: {
      kind: { type: "string", enum: Object.keys(KINDS) }, city: { type: "string", description: "City with its state or country, e.g. Austin, Texas" },
      website: { type: "string", enum: ["any", "missing", "listed"], description: "missing = only those without a website on the map" },
      limit: { type: "integer", description: "1 to 30" } } } },
  { name: "check_website", description: "Open a business's website: whether it works, its title, whether it is made for phones, contact details on the page, and the start of its text.",
    parameters: { type: "object", additionalProperties: false, required: ["url"], properties: { url: { type: "string" } } } },
];

async function findBusinesses(a: Record<string, unknown>, signal: AbortSignal) {
  const kind = KINDS[s(a.kind)], city = s(a.city);
  if (!kind) return { error: `kind must be one of: ${Object.keys(KINDS).join(", ")}` };
  if (!city) return { error: "city is required" };
  const limit = Math.min(Math.max(Math.round(Number(a.limit) || 15), 1), 30);
  const place = await fetch(`https://nominatim.openstreetmap.org/search?${new URLSearchParams({ q: city, format: "jsonv2", limit: "1", "accept-language": "en", addressdetails: "1" })}`, { headers: UA, signal });
  if (!place.ok) { await place.body?.cancel(); return { error: "The map did not answer. Try again in a moment." }; }
  const p = (await place.json())[0];
  if (!p) return { error: `"${city}" was not found on the map. Add the state or country.` };
  const [south, north, west, east] = (p.boundingbox as string[]).map(Number);
  if (![south, north, west, east].every(Number.isFinite)) return { error: "The map did not answer. Try again in a moment." };
  if (north - south > 1.6 || east - west > 1.6) return { error: "That area is too big. Name one city." };
  const web = a.website === "missing" ? '[!"website"][!"contact:website"]' : a.website === "listed" ? '["website"]' : "";
  // a few extra, because some come without a usable name
  const q = `[out:json][timeout:25][bbox:${south},${west},${north},${east}];(${kind.map((k) => `nwr[${k}]["name"][!"brand"]${web};`).join("")});out center tags ${limit * 2};`;
  const r = await fetch("https://overpass-api.de/api/interpreter", { method: "POST", headers: { ...UA, "content-type": "application/x-www-form-urlencoded" }, body: new URLSearchParams({ data: q }), signal });
  if (!r.ok) { await r.body?.cancel(); return { error: "The map is busy. Try again in a moment." }; }
  const found = ((await r.json()).elements ?? []) as { type: string; id: number; tags: Record<string, string> }[];
  const businesses = found.filter((e) => !e.tags.brand).slice(0, limit).map(({ type, id, tags: t }) => ({
    business: t.name, street: [t["addr:housenumber"], t["addr:street"]].filter(Boolean).join(" ") || undefined, city: t["addr:city"], postcode: t["addr:postcode"],
    phone: t.phone ?? t["contact:phone"], email: t.email ?? t["contact:email"], website: t.website ?? t["contact:website"],
    instagram: t["contact:instagram"], whatsapp: t["contact:whatsapp"], source_url: `https://www.openstreetmap.org/${type}/${id}`,
  }));
  return { place: p.display_name, country_code: p.address?.country_code?.toUpperCase(), source: "OpenStreetMap", chains_left_out: true, businesses };
}

/** Public names only: no IP addresses, ports, logins, or names that point inside a network. */
export function publicUrl(raw: string): URL | null {
  let u: URL;
  try { u = new URL(/^https?:\/\//i.test(raw) ? raw : `https://${raw}`); } catch { return null; }
  const h = u.hostname.toLowerCase();
  return /^https?:$/.test(u.protocol) && !u.port && !u.username && /\.[a-z]{2,}$/.test(h) && !/(^|\.)(localhost|local|internal|intranet|lan|home|corp|arpa)$/.test(h) ? u : null;
}

async function start(res: Response, max: number) {
  const reader = res.body?.getReader(); if (!reader) return "";
  const parts: Uint8Array[] = []; let size = 0;
  while (size < max) { const { done, value } = await reader.read(); if (done) break; parts.push(value); size += value.length; }
  await reader.cancel().catch(() => {});
  return new TextDecoder().decode(await new Blob(parts as BlobPart[]).arrayBuffer());
}

async function checkWebsite(a: Record<string, unknown>, signal: AbortSignal) {
  let u = publicUrl(s(a.url, 500));
  if (!u) return { error: "That is not a public web address" };
  const limit = AbortSignal.any([signal, AbortSignal.timeout(12_000)]);
  try {
    for (let hop = 0; hop < 5; hop++) {
      const r: Response = await fetch(u, { headers: { ...UA, accept: "text/html" }, redirect: "manual", signal: limit });
      const to = r.headers.get("location");
      if (r.status >= 300 && r.status < 400 && to) {
        await r.body?.cancel(); u = publicUrl(new URL(to, u).href);
        if (!u) return { error: "The site sends visitors to an address that is not public" };
        continue;
      }
      if (!r.ok) { await r.body?.cancel(); return { works: false, status: r.status, url: u.href, note: "The site may also be refusing automated visits." }; }
      if (!/html/i.test(r.headers.get("content-type") ?? "")) { await r.body?.cancel(); return { works: true, url: u.href, note: "Not a web page" }; }
      const html = await start(r, 400_000);
      const body = html.replace(/<(script|style|noscript|svg)[\s\S]*?<\/\1>/gi, " ").replace(/<[^>]+>/g, " ").replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/\s+/g, " ").trim();
      const links = [...html.matchAll(/href=["'](mailto:|tel:|https?:\/\/(?:www\.)?(?:instagram|facebook|wa)\.[a-z]+\/)([^"'?]+)/gi)].map((m) => m[1].toLowerCase() + m[2]);
      return {
        works: true, url: u.href, https: u.protocol === "https:", title: html.match(/<title[^>]*>([^<]*)/i)?.[1].trim().slice(0, 200),
        made_for_phones: /<meta[^>]+name=["']?viewport/i.test(html), copyright_year: body.match(/(?:©|copyright)\D{0,12}(20\d\d)/i)?.[1],
        contact_links: [...new Set(links)].slice(0, 12), text: body.slice(0, 1800),
      };
    }
    return { error: "The site keeps redirecting" };
  } catch (e) {
    if (signal.aborted) throw e;
    return { works: false, url: u?.href, note: "It did not open: the address may be wrong or the site is down." };
  }
}

/** The lookup with this name, or null when it isn't one. */
export function lookup(name: string, args: Record<string, unknown>, signal: AbortSignal): Promise<unknown> | null {
  return name === "find_businesses" ? findBusinesses(args, signal) : name === "check_website" ? checkWebsite(args, signal) : null;
}
/** Who may look things up. */
export const toolsFor = (agent?: string) => LOOKUP_TOOLS.filter((t) => t.name === "check_website" ? ["hunter", "jordan", "top_g"].includes(agent ?? "") : ["hunter", "top_g"].includes(agent ?? ""));
