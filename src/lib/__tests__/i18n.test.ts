import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { TR, fromHeader } from "@/i18n/core";
import { ES } from "@/i18n/es";
import { AGENT_RPCS } from "../agent-api";
import { ACTION_LABEL, EXIT_STAGES, STAGES } from "../constants";
import { DOMAIN_LABEL, PROBLEM_LABEL, QUALITY_FILTERS } from "../quality";

const files = (dir: string): string[] => readdirSync(dir, { withFileTypes: true })
  .flatMap((f) => (f.isDirectory() ? files(join(dir, f.name)) : /\.tsx?$/.test(f.name) ? [join(dir, f.name)] : []));

describe("Spanish", () => {
  it("has a line for every text in the code", () => {
    const missing = new Set<string>();
    for (const f of files("src").filter((x) => !x.includes("__tests__") && !x.includes("i18n"))) {
      for (const m of readFileSync(f, "utf8").matchAll(/\b(?:tr|pageTitle)\(("(?:[^"\\]|\\.)*")/g)) {
        const key = JSON.parse(m[1]) as string;
        if (!Object.hasOwn(ES, key)) missing.add(key);
      }
    }
    const shared = [...Object.values(ACTION_LABEL), ...[...STAGES, ...EXIT_STAGES].map((x) => x.label), ...Object.values(DOMAIN_LABEL),
      ...Object.values(PROBLEM_LABEL), ...QUALITY_FILTERS.map((x) => x.label), ...Object.values(AGENT_RPCS).flat().map((x) => x.does)];
    for (const key of shared) if (!Object.hasOwn(ES, key)) missing.add(key);
    expect([...missing]).toEqual([]);
  });

  it("uses only values the English text has", () => {
    const slots = (s: string) => new Set([...s.matchAll(/\{(\d)/g)].map((m) => m[1]));
    const bad = Object.entries(ES).filter(([en, es]) => [...slots(es)].some((n) => !slots(en).has(n))).map(([en]) => en);
    expect(bad).toEqual([]);
  });

  it("fills values, plurals and unknown texts", () => {
    expect(TR.es("{0} blocker{1}", 2, "s")).toBe("2 bloqueos");
    expect(TR.es("{0} blocker{1}", 1, "")).toBe("1 bloqueo");
    expect(TR.es("Café Altura")).toBe("Café Altura");
    expect(TR.en("{0} drafts", 3)).toBe("3 drafts");
  });

  it("follows the browser's language", () => {
    expect(fromHeader("es-BO,es;q=0.9,en;q=0.8")).toBe("es");
    expect(fromHeader("en-GB,en;q=0.9,es;q=0.5")).toBe("en");
    expect(fromHeader(null)).toBe("en");
  });
});
