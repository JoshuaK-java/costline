import type { NextConfig } from "next";

import { env, serverEnv } from "./lib/env";

// Validate env vars before anything builds: importing lib/env checks the public ones, and
// serverEnv() the server-only ones. A bad or missing value stops `next build` / `next dev` here.
serverEnv();

const isDev = process.env.NODE_ENV === "development";

// The Supabase origin this build talks to. Hosted projects are already covered by
// *.supabase.co; this adds the local one (http://127.0.0.1:54321) when running against the CLI.
const supabaseOrigin = new URL(env.NEXT_PUBLIC_SUPABASE_URL).origin;
const supabaseWs = supabaseOrigin.replace(/^http/, "ws");

/**
 * Content-Security-Policy, in REPORT-ONLY mode for now: the browser logs violations to the
 * console but blocks nothing. Switch to enforcing (ideally with nonces via proxy.ts) in CL-236.
 */
const csp = [
  "default-src 'self'",
  `img-src 'self' data: blob: https://*.supabase.co ${supabaseOrigin}`,
  `connect-src 'self' https://*.supabase.co wss://*.supabase.co https://*.ingest.sentry.io ${supabaseOrigin} ${supabaseWs}`,
  // React needs eval in dev only (better error stacks); production never uses it.
  `script-src 'self' 'unsafe-inline'${isDev ? " 'unsafe-eval'" : ""}`,
  "style-src 'self' 'unsafe-inline'",
  "font-src 'self'",
  "object-src 'none'",
  "base-uri 'self'",
  "frame-ancestors 'none'",
].join("; ");

const securityHeaders = [
  // Always use HTTPS for 2 years. Don't submit to the preload list until the custom domain is final.
  { key: "Strict-Transport-Security", value: "max-age=63072000; includeSubDomains; preload" },
  // Don't guess file types (stops a "text" upload being run as a script).
  { key: "X-Content-Type-Options", value: "nosniff" },
  // Never show the app inside another site's frame (clickjacking).
  { key: "X-Frame-Options", value: "DENY" },
  // Send only the origin, not full URLs, to other sites.
  { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
  // Camera for quick add (RCP-6) on our own pages only; no microphone or location.
  { key: "Permissions-Policy", value: "camera=(self), microphone=(), geolocation=()" },
  { key: "Content-Security-Policy-Report-Only", value: csp },
];

const nextConfig: NextConfig = {
  cacheComponents: true,
  partialPrefetching: true,
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
  async headers() {
    return [{ source: "/(.*)", headers: securityHeaders }];
  },
};

export default nextConfig;
