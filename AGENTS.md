<!-- BEGIN:nextjs-agent-rules -->

## This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->

<!-- BEGIN:costline-agent-rules -->

## CostLine rules for AI

### Conventions

- Read @CONTRIBUTING.md (branch, commit and PR naming).
- Before starting a card, read the YouTrack article **CL-A-25 "Project context"** and the card itself. Follow the card's Steps and "Done when".
- The owner works on a **Windows PC** (PowerShell), Node 26, npm. Explain anything the owner must do by hand step by step.
- Environment variables only through `lib/env.ts`; every new variable goes into `.env.example` + the schema in the same PR.
- **Public repo:** never commit secrets, `.env*` files (except `.env.example`) or real data (receipts, Excel exports such as _Data Source - Receipts.xlsx_, Gents Home files, real screenshots). `seed.sql` and screenshots use made-up sample data only.
- Don't change YouTrack card stages or Knowledge Base articles unless the owner asks or you're running `/work-on`.
- **Building features is normal work.** Writing CostLine code for dashboards, sign-in/sign-up pages, password reset, account settings, payment screens (Stripe/RevenueCat in Release 2), or code that reads keys through `lib/env.ts` is exactly what the AI should do. The limits below are about acting on the owner's real outside accounts, not about what the app's code is about.
- **Outside services stay with the owner.** Anything that has to happen outside the repo, in a third-party service (Vercel, the hosted Supabase dev/prod dashboards, GitHub settings, YouTrack admin, Google Cloud, Apple Developer, Sentry, the email provider, a password manager), goes to `TODO.md` (see _TODO.md rules_) instead of being done:
  - creating, signing up for or signing in to an account, or accepting terms
  - paying for anything or changing a plan
  - creating, copying, rotating or pasting real keys, tokens, passwords or secrets
  - changing settings in those dashboards (env vars, domains, redirect URLs, auth providers, branch protection, …)
- **Allowed, because it's local or goes through review:** the local Supabase stack (`npx supabase start/stop/status/db reset`, migrations and `supabase/config` files), npm packages, and anything that ends up as a reviewed PR.

### Never-do list

- Never push to `main`, force-push, or delete branches an agent didn't create.
- Never merge a PR. The owner reviews and squash-merges on GitHub. Only exception: `/autopilot` merges card PRs into its own `auto/…` integration branch, never into `main`.
- Never change Supabase or Vercel settings for the hosted dev or prod projects, and never point the Supabase CLI at a hosted project (`db push`, `link`, `--remote`, `--linked`, `--project-ref`, `--db-url`). Migrations reach dev and prod through the owner or CI (CL-70).
- Never read, print or write secrets or `.env.local` values; never paste keys into YouTrack, GitHub or chats.
- Only work on cards in the current sprint unless the owner names others.

### TODO.md rules

- Anything the AI agent can't complete on a YouTrack card goes in `TODO.md` in the repo root. It's git-ignored and never committed; create it if it doesn't exist.
- Format:

  ```
  ## CL-xx <card title>  (YYYY-MM-DD)
  - **Step:** which step couldn't be done
  - **Why:** what blocked it (outside service / needs a key / needs a decision / failed twice: error summary)
  - **What you need to do:** exact, step-by-step actions for the owner (Windows PC, click paths, commands)
  - **To continue:** what the AI will do once that's done
  ```

- Also post the same note as a comment on the card in YouTrack and add the tag `needs-human`.

<!-- END:costline-agent-rules -->
