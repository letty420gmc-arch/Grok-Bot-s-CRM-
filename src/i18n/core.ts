import { ES } from "./es";

export type Lang = "en" | "es";
export const LANG_COOKIE = "squad-lang";
export type Arg = string | number | boolean | null | undefined;
export type Translate = ((text: string, ...args: Arg[]) => string) & { lang: Lang };

export const isLang = (v: unknown): v is Lang => v === "en" || v === "es";
/** The first language the browser asks for that we have; English otherwise. */
export const fromHeader = (accept: string | null | undefined): Lang =>
  (accept ?? "").split(",").map((x) => x.trim().slice(0, 2).toLowerCase()).find(isLang) ?? "en";

/** "{0} leads" takes values in order; "{1|s}" writes "s" only when value 1 is there (plurals). */
export function fill(text: string, args: Arg[]) {
  return text.replace(/\{(\d+)(?:\|([^}]*))?\}/g, (_, i, word) => {
    const v = args[Number(i)];
    if (word != null) return v ? word : "";
    return v == null || typeof v === "boolean" ? "" : String(v);
  });
}

/** The English text is the key, so a text without a translation still reads correctly. */
function make(lang: Lang): Translate {
  const tr = (text: string, ...args: Arg[]) => (text ? fill((lang === "es" && Object.hasOwn(ES, text) ? ES[text] : undefined) ?? text, args) : text);
  return Object.assign(tr, { lang });
}
export const TR: Record<Lang, Translate> = { en: make("en"), es: make("es") };
