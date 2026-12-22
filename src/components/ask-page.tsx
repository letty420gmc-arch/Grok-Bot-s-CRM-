import { Sparkles } from "lucide-react";
import { AskView } from "@/components/ask-view";
import { Empty, PageHeader } from "@/components/ui";
import { askableAgents, requireOwner } from "@/lib/owner";
import { isLive, worldLink } from "@/lib/supabase/env";

export async function AskPage({ team, agent }: { team: "agency" | "gigs"; agent?: string }) {
  await requireOwner();
  const agents = await askableAgents(team);
  const first = agents.find((a) => a.code === agent)?.code ?? agents[0]?.code;
  return (
    <div className="flex min-h-[calc(100dvh-3rem)] flex-col">
      <PageHeader title="Ask an agent" icon={<Sparkles />} subtitle="Prompt any agent, here or by clicking its robot in 3D World. It is the same conversation in both places, and only you can see it." />
      {first ? <AskView key={team} agents={agents} first={first} live={isLive} worldHref={worldLink(team, first)} /> : <Empty title="No agents in this team yet" />}
    </div>
  );
}
