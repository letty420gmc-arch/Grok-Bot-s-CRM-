import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { SUPABASE_ANON_KEY, SUPABASE_URL } from "@/lib/supabase/env";

/** The plan bridge, filled in with this CRM's public address and public key (the same two every visitor's browser gets). */
export async function GET() {
  const src = await readFile(join(process.cwd(), "bridge", "squad-bridge.mjs"), "utf8");
  return new Response(src.replace("__SUPABASE_URL__", SUPABASE_URL).replace("__SUPABASE_ANON_KEY__", SUPABASE_ANON_KEY), {
    headers: { "content-type": "text/javascript; charset=utf-8", "content-disposition": 'attachment; filename="squad-bridge.mjs"', "cache-control": "no-store" },
  });
}
