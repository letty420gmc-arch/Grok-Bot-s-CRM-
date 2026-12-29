import { getT, pageTitle } from "@/i18n/server";
import { headers } from "next/headers";
import Link from "next/link";
import { redirect } from "next/navigation";
import { Alert, AuthCard } from "@/components/auth-card";
import { isLive } from "@/lib/supabase/env";
import { supabaseServer } from "@/lib/supabase/server";

export const generateMetadata = pageTitle("Forgot password");

async function send(formData: FormData) {
  "use server";
  const h = await headers();
  const host = h.get("x-forwarded-host") ?? h.get("host") ?? "";
  const origin = `${/^(localhost|127\.)/.test(host) ? "http" : "https"}://${host}`;
  const sb = await supabaseServer();
  const { error } = await sb.auth.resetPasswordForEmail(String(formData.get("email") ?? "").trim(), { redirectTo: `${origin}/auth/callback` });
  // Same answer whether or not the address has an account; only "too many emails" is worth telling apart.
  redirect(error?.status === 429 ? "/login/forgot?wait=1" : "/login/forgot?sent=1");
}

export default async function ForgotPage({ searchParams }: { searchParams: Promise<{ sent?: string; wait?: string }> }) {
  const tr = await getT();
  if (!isLive) redirect("/");
  const { sent, wait } = await searchParams;
  return (
    <AuthCard title={tr("Forgot your password?")}>
      {sent ? (
        <p className="mt-2 text-[13.5px] text-ink-2">{tr("If that email has an account, a link to set a new password is on its way. Open it in this same browser. It can take a few minutes; check spam too.")}</p>) : (
        <form action={send} className="mt-2">
          <p className="mb-5 text-[13.5px] text-ink-2">{tr("We'll email you a link to set a new one. The AI agents have no mailbox: an owner gives them a new password on the Logins page.")}</p>
          {wait && <Alert>{tr("Too many emails were sent just now. Wait a few minutes and try again.")}</Alert>}
          <label className="label" htmlFor="email">{tr("Email")}</label>
          <input id="email" name="email" type="email" required autoComplete="email" autoCapitalize="none" className="input mb-4 h-10" />
          <button className="btn-primary h-10 w-full justify-center">{tr("Email me a link")}</button>
        </form>)}
      <Link href="/login" className="mt-5 inline-block text-[13px] text-accent-2 hover:underline">{tr("Back to sign in")}</Link>
    </AuthCard>
  );
}
