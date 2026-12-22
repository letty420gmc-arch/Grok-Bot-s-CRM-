// Sets a new password on an AI agent's login (or the caller's own) and returns it once.
// Who may do that is decided in the database: public.authorize_login_reset().
import { admin, caller, CORS, json } from "../_shared/http.ts";

/** 24 characters from an alphabet without look-alikes, about 139 bits. */
function password() {
  const abc = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  let out = "";
  while (out.length < 24) for (const b of crypto.getRandomValues(new Uint8Array(32))) if (b < 224 && out.length < 24) out += abc[b % 56];
  return `${out.slice(0, 6)}-${out.slice(6, 12)}-${out.slice(12, 18)}-${out.slice(18)}`;
}

export async function handle(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  const me = await caller(req);
  if (!me) return json({ error: "Sign in again" }, 401);
  const { agent } = await req.json().catch(() => ({}));
  const { data: id, error } = await me.client.rpc("authorize_login_reset", { p_agent: String(agent ?? "") });
  if (error) return json({ error: error.message }, 403);
  const next = password();
  const { data, error: failed } = await admin().auth.admin.updateUserById(id, { password: next });
  if (failed) return json({ error: "The password could not be changed. Nothing was changed." }, 500);
  return json({ email: data.user.email, password: next });
}

if (import.meta.main) Deno.serve(handle);
