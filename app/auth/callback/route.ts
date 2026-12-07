import { NextResponse, type NextRequest } from "next/server";

import { safeNextPath } from "@/lib/auth/safe-next";
import { createClient } from "@/lib/supabase/server";

/**
 * OAuth callback (CL-48). Google (via Supabase Auth) sends the user back here with `?code=…`.
 * We swap the code for a session (stored in cookies by the server client), then continue to
 * `next`, which must be a path on this site (no open redirect).
 *
 * Follows Supabase's "Server-Side Auth for Next.js" guide (PKCE flow).
 */
export async function GET(request: NextRequest) {
  const { searchParams, origin } = request.nextUrl;
  const code = searchParams.get("code");
  const next = safeNextPath(searchParams.get("next"));

  if (code) {
    const supabase = await createClient();
    const { error } = await supabase.auth.exchangeCodeForSession(code);
    if (!error) {
      return NextResponse.redirect(new URL(next, origin));
    }
  }

  // No code, or the exchange failed (expired / reused code, provider error): back to sign-in.
  const signIn = new URL("/sign-in", origin);
  signIn.searchParams.set("error", "callback");
  return NextResponse.redirect(signIn);
}
