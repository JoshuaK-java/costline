// Sentry in the browser (CL-75). Shared settings (DSN, environment, privacy) are in lib/sentry.ts.
// https://docs.sentry.io/platforms/javascript/guides/nextjs/
// No Session Replay on purpose: screens show receipts with personal data.

import * as Sentry from "@sentry/nextjs";

import { sentryOptions } from "@/lib/sentry";

Sentry.init(sentryOptions);

export const onRouterTransitionStart = Sentry.captureRouterTransitionStart;
