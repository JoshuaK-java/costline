// Sentry on the server (Node.js runtime), loaded by instrumentation.ts (CL-75).
// Shared settings (DSN, environment, privacy) are in lib/sentry.ts.
// https://docs.sentry.io/platforms/javascript/guides/nextjs/

import * as Sentry from "@sentry/nextjs";

import { sentryOptions } from "@/lib/sentry";

Sentry.init(sentryOptions);
