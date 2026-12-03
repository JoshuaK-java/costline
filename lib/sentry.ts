import { env } from "@/lib/env";

/**
 * Sentry settings shared by the browser (`instrumentation-client.ts`), server
 * (`sentry.server.config.ts`) and edge (`sentry.edge.config.ts`) setups (CL-75).
 *
 * - No DSN (local without NEXT_PUBLIC_SENTRY_DSN, CI) = Sentry sends nothing.
 * - `environment` keeps production, preview and local errors apart in Sentry.
 * - No Session Replay and no personal data: receipts can show names, addresses and amounts.
 */
const environment = env.NEXT_PUBLIC_VERCEL_ENV ?? "development";

export const sentryOptions = {
  dsn: env.NEXT_PUBLIC_SENTRY_DSN,
  environment,

  // Share of requests traced for performance. All of them outside production; 10% in
  // production to stay inside the free plan's span quota.
  tracesSampleRate: environment === "production" ? 0.1 : 1,

  // Turns off collection of data that could identify users. Adjust per category:
  // https://docs.sentry.io/platforms/javascript/configuration/options/#dataCollection
  dataCollection: {
    userInfo: false,
    graphQL: { document: false, variables: false },
    genAI: { inputs: false, outputs: false },
    databaseQueryData: false,
    queues: false,
    httpBodies: [],
    httpHeaders: { deny: ["forwarded", "-ip", "remote-", "via", "-user"] },
    cookies: { deny: ["forwarded", "-ip", "remote-", "via", "-user"] },
    urlQueryParams: { deny: ["forwarded", "-ip", "remote-", "via", "-user"] },
  },
};
