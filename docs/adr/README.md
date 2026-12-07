# Architecture decision records

Short records of _why_ a big technical choice was made (see [ADR 0001](0001-record-architecture-decisions.md)). The quick list of all decisions is the YouTrack **Decision log**; ADRs hold the reasoning.

To add one: copy [`0000-template.md`](0000-template.md) to the next number, fill it in, add it below, and link it from the Decision log row. Don't edit an Accepted ADR; supersede it with a new one.

| ADR                                           | Decision                                    | Status   |
| --------------------------------------------- | ------------------------------------------- | -------- |
| [0001](0001-record-architecture-decisions.md) | Record architecture decisions               | Accepted |
| [0002](0002-stack-nextjs-supabase-vercel.md)  | Stack: Next.js, Supabase and Vercel         | Accepted |
| [0003](0003-supabase-region.md)               | Supabase region: us-east-1                  | Accepted |
| [0004](0004-supabase-new-api-keys.md)         | Supabase publishable and secret keys        | Accepted |
| [0005](0005-secret-scanning-gitleaks.md)      | Secret scanning: GitHub + gitleaks          | Accepted |
| [0006](0006-offline-sync-dexie.md)            | Offline storage and sync: Dexie             | Accepted |
| [0007](0007-rls-helper-functions.md)          | Row-Level Security through helper functions | Proposed |
