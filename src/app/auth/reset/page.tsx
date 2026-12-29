import { getT, pageTitle } from "@/i18n/server";
import Link from "next/link";
import { redirect } from "next/navigation";
import { Alert, AuthCard } from "@/components/auth-card";
import { isLive } from "@/lib/supabase/env";
import { supabaseServer } from "@/lib/supabase/server";

export const generateMetadata = pageTitle("Set a new password");

async function save(formData: FormData) {
  "use server";
  const tr = await getT();
  const password = String(formData.get("password") ?? "");
  const fail = (m: string): never => redirect(`/auth/reset?error=${encodeURIComponent(m)}`);
  if (password.length < 12) fail(tr("Use at least 12 characters."));
  if (password !== String(formData.get("again") ?? "")) fail(tr("The two passwords are not the same."));
  const { error } = await (await supabaseServer()).auth.updateUser({ password });
  if (error) fail(error.message);
  redirect("/");
}

export default async function ResetPage({ searchParams }: { searchParams: Promise<{ error?: string }> }) {
  const tr = await getT();
  if (!isLive) redirect("/");
  const { data: { user } } = await (await supabaseServer()).auth.getUser();
  if (!user) redirect("/login");
  const { error } = await searchParams;
  return (
    <AuthCard title={tr("Set a new password")}>
      <form action={save} className="mt-2">
        <p className="mb-5 break-words text-[13.5px] text-ink-2">{tr("For {0}. It works in both the CRM and 3D World.", user.email)}</p>
        {error && <Alert>{tr(error)}</Alert>}
        <input type="hidden" name="username" autoComplete="username" value={user.email ?? ""} readOnly />
        <label className="label" htmlFor="password">{tr("New password (at least 12 characters)")}</label>
        <input id="password" name="password" type="password" required minLength={12} autoComplete="new-password" className="input mb-4 h-10" />
        <label className="label" htmlFor="again">{tr("Again")}</label>
        <input id="again" name="again" type="password" required minLength={12} autoComplete="new-password" className="input mb-5 h-10" />
        <button className="btn-primary h-10 w-full justify-center">{tr("Save password")}</button>
      </form>
      <Link href="/" className="mt-5 inline-block text-[13px] text-accent-2 hover:underline">{tr("Back to the CRM")}</Link>
    </AuthCard>
  );
}
