import { getT, pageTitle } from "@/i18n/server";
import { KeyRound } from "lucide-react";
import { type Login, LoginsView } from "@/components/logins-view";
import { PageHeader } from "@/components/ui";
import { getTables } from "@/lib/data";
import { requireOwner } from "@/lib/owner";
import { isLive } from "@/lib/supabase/env";
import { supabaseServer } from "@/lib/supabase/server";

export const generateMetadata = pageTitle("Logins");

async function load(): Promise<Login[]> {
  if (isLive) {
    const { data, error } = await (await supabaseServer()).rpc("list_logins");
    if (error) throw new Error(error.message);
    return data as Login[];
  }
  const { agents } = await getTables("agents");
  return agents.map((a) => ({
    code: a.code, name: a.name, title: a.title, kind: a.kind, team: a.team ?? "agency", color: a.color, active: true,
    email: `${a.code.replace(/_/g, "-")}@example.com`, last_sign_in_at: null, can_reset: a.kind === "ai",
  }));
}

export default async function LoginsPage() {
  const tr = await getT();
  const me = await requireOwner();
  return (
    <>
      <PageHeader title={tr("Logins")} icon={<KeyRound />} subtitle={tr("Who signs in with what. The same login works in the CRM and in 3D World. Passwords are stored scrambled, so nobody can look one up; make a new one instead.")} />
      <div className="p-4 md:p-8"><LoginsView logins={await load()} me={me.code} live={isLive} /></div>
    </>
  );
}
