import { NextResponse, type NextRequest } from "next/server";
import { supabaseServer } from "@/lib/supabase/server";

/** Where the password email's link lands: signs the visitor in, then asks for the new password. */
export async function GET(request: NextRequest) {
  const code = request.nextUrl.searchParams.get("code");
  const { error } = code ? await (await supabaseServer()).auth.exchangeCodeForSession(code) : { error: true };
  const to = error
    ? `/login?error=${encodeURIComponent("That link has expired or was opened in a different browser. Ask for a new one.")}`
    : "/auth/reset";
  return NextResponse.redirect(new URL(to, request.url));
}
