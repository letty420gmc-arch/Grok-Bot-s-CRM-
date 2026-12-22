import { createClient } from "npm:@supabase/supabase-js@2.119.0";

// Called from Squad CRM and Squad World. Access is decided by the caller's own sign-in token (never cookies),
// so any origin may call; without a valid owner token every request is refused.
export const CORS = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, x-client-info, apikey, content-type",
  "access-control-allow-methods": "POST, OPTIONS",
};

export const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "content-type": "application/json", "cache-control": "no-store" } });

const URL_ = Deno.env.get("SUPABASE_URL")!;
const opts = { auth: { persistSession: false, autoRefreshToken: false } };
export const admin = () => createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, opts);

/** The signed-in caller: their id, and a client that acts as them (so the database applies their permissions). */
export async function caller(req: Request) {
  const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const { data } = await admin().auth.getUser(token);
  if (!data.user) return null;
  const client = createClient(URL_, Deno.env.get("SUPABASE_ANON_KEY")!, { ...opts, global: { headers: { Authorization: `Bearer ${token}` } } });
  return { id: data.user.id, client };
}
