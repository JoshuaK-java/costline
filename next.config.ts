import { withSentryConfig } from "@sentry/nextjs/config";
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

// Vercel adds its toolbar (comments/feedback, loaded from vercel.live) to preview deployments.
// Allow it there only; production and local builds stay strict. VERCEL_ENV is set by Vercel at build.
const isPreview = process.env.VERCEL_ENV === "preview";
const toolbar = (sources: string) => (isPreview ? ` ${sources}` : "");

/**
 * Content-Security-Policy, in REPORT-ONLY mode for now: the browser logs violations to the
 * console but blocks nothing. Switch to enforcing (ideally with nonces via proxy.ts) in CL-236.
 */
const csp = [
  "default-src 'self'",
  `img-src 'self' data: blob: https://*.supabase.co ${supabaseOrigin}${toolbar("https://vercel.live https://vercel.com")}`,
  `connect-src 'self' https://*.supabase.co wss://*.supabase.co https://*.ingest.sentry.io https://*.ingest.us.sentry.io ${supabaseOrigin} ${supabaseWs}${toolbar("https://vercel.live wss://ws-us3.pusher.com")}`,
  // React needs eval in dev only (better error stacks); production never uses it.
  `script-src 'self' 'unsafe-inline'${isDev ? " 'unsafe-eval'" : ""}${toolbar("https://vercel.live")}`,
  `style-src 'self' 'unsafe-inline'${toolbar("https://vercel.live")}`,
  `font-src 'self'${toolbar("https://vercel.live https://assets.vercel.com")}`,
  `frame-src 'self'${toolbar("https://vercel.live")}`,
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

export default withSentryConfig(nextConfig, {
  // For all available options, see:
  // https://docs.sentry.io/platforms/javascript/guides/nextjs/sourcemaps/uploading/bundler-plugin-options/

  org: "costline",

  project: "costline",

  // Source maps (readable stack traces) are uploaded only from Vercel builds, which have
  // SENTRY_AUTH_TOKEN set (Sensitive). Local and CI builds skip the upload.
  authToken: serverEnv().SENTRY_AUTH_TOKEN,
  sourcemaps: { disable: process.env.VERCEL ? false : "disable-upload" },

  // Don't send build-time usage data about this plugin to Sentry.
  telemetry: false,

  // Only print logs for uploading source maps in CI
  silent: !process.env.CI,

  // For all available options, see:
  // https://docs.sentry.io/platforms/javascript/guides/nextjs/manual-setup/

  // Upload a larger set of source maps for prettier stack traces (increases build time)
  widenClientFileUpload: true,

  // Route browser requests to Sentry through a Next.js rewrite to circumvent ad-blockers.
  // This can increase your server load as well as your hosting bill.
  // Note: Check that the configured route will not match with your Next.js middleware, otherwise reporting of client-
  // side errors will fail.
  tunnelRoute: "/monitoring",

  webpack: {
    // Enables automatic instrumentation of Vercel Cron Monitors. (Does not yet work with App Router route handlers.)
    // See the following for more information:
    // https://docs.sentry.io/product/crons/
    // https://vercel.com/docs/cron-jobs
    automaticVercelMonitors: true,

    // Tree-shaking options for reducing bundle size
    treeshake: {
      // Automatically tree-shake Sentry logger statements to reduce bundle size
      removeDebugLogging: true,
    },
  },
});
