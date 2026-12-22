import { Plug } from "lucide-react";
import { ConnectionsView } from "@/components/connections-view";
import { PageHeader } from "@/components/ui";
import { requireOwner } from "@/lib/owner";
import { isLive } from "@/lib/supabase/env";

export const metadata = { title: "AI connections" };

export default async function ConnectionsPage() {
  await requireOwner();
  return (
    <>
      <PageHeader title="AI connections" icon={<Plug />} subtitle="The AI that answers when you prompt an agent. Use an API key, a monthly plan, or both. Your connections are private to you." />
      <ConnectionsView live={isLive} />
    </>
  );
}
