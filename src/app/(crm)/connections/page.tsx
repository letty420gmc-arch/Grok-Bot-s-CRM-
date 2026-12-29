import { getT, pageTitle } from "@/i18n/server";
import { Plug } from "lucide-react";
import { ConnectionsView } from "@/components/connections-view";
import { PageHeader } from "@/components/ui";
import { requireOwner } from "@/lib/owner";
import { isLive } from "@/lib/supabase/env";

export const generateMetadata = pageTitle("AI connections");

export default async function ConnectionsPage() {
  const tr = await getT();
  await requireOwner();
  return (
    <>
      <PageHeader title={tr("AI connections")} icon={<Plug />} subtitle={tr("The AI that answers when you prompt an agent. Use an API key, a monthly plan, or both. Your connections are private to you.")} />
      <ConnectionsView live={isLive} />
    </>
  );
}
