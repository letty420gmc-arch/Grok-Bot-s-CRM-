import { notFound } from "next/navigation";
import { getMe, getTables } from "@/lib/data";
import type { AskAgent } from "@/lib/ask";

/** AI connections, prompting and logins are for the two owners; everyone else gets the not-found page. */
export async function requireOwner() {
  const me = await getMe();
  if (!me || !["letty", "marvin"].includes(me.code)) notFound();
  return me;
}

export const CLAUDE: AskAgent = { code: "claude", name: "Claude", title: "Builder of the CRM and 3D World", color: "#d97757", kind: "ai", team: "agency" };

export async function askableAgents(team: "agency" | "gigs"): Promise<AskAgent[]> {
  const { agents } = await getTables("agents");
  const list = agents.filter((a) => a.kind === "ai" && a.active !== false && (a.team ?? "agency") === team)
    .map((a) => ({ code: a.code as string, name: a.name, title: a.title, color: a.color, kind: "ai" as const, team }));
  return team === "agency" ? [...list, CLAUDE] : list;
}
