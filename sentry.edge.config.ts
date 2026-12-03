// Sentry for edge features (proxy.ts, edge routes), loaded by instrumentation.ts (CL-75).
// Also needed when running locally. Shared settings (DSN, environment, privacy) are in lib/sentry.ts.
// https://docs.sentry.io/platforms/javascript/guides/nextjs/

import * as Sentry from "@sentry/nextjs";

import { sentryOptions } from "@/lib/sentry";

Sentry.init(sentryOptions);
