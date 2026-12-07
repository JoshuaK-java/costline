# CostLine

Track construction spending: receipts, phases, categories, vendors and dashboards. A web app that installs on iPhone as a PWA.
Built with **Next.js 16** (App Router, TypeScript, Tailwind) · **Supabase** (Postgres, Auth, Storage, RLS) · **Vercel** · **Sentry**.

- **Tasks:** [YouTrack, project CL](https://costline.youtrack.cloud). Every change belongs to a card `CL-xx`.
- **Build docs:** YouTrack Knowledge Base → _CostLine Build Docs_. Start with **Project context** (CL-A-25), then **Setup guides** (how each service was set up).
- **Production:** https://costline-psi.vercel.app

> The commands below are written for **Windows PowerShell** (the owner's setup). They work the same in a macOS/Linux terminal unless a line says otherwise.

## Requirements

| Tool                                | Why                                                                                                                             | Install (Windows)                                                                                |
| ----------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| **Node.js 26** (see `.nvmrc`) + npm | runs the app; `package.json` requires `26.x`                                                                                    | `winget install OpenJS.NodeJS.LTS` (check `node -v` shows v26), or nvm-windows: `nvm install 26` |
| **Git**                             | version control                                                                                                                 | `winget install Git.Git`                                                                         |
| **Docker Desktop** (WSL 2)          | runs the local Supabase stack                                                                                                   | `winget install Docker.DockerDesktop`, then start it once and accept the WSL 2 prompt            |
| **gitleaks**                        | **required**: the pre-commit hook refuses to commit without it (secret scan)                                                    | `winget install Gitleaks.Gitleaks`, then open a **new** terminal                                 |
| **VS Code** (recommended)           | the repo's `.vscode/` settings format on save; install the recommended **Prettier** and **ESLint** extensions when VS Code asks | `winget install Microsoft.VisualStudioCode`                                                      |
| **GitHub CLI** (`gh`, optional)     | PRs and CI logs from the terminal; needed by the `/work-on` AI workflow                                                         | `winget install GitHub.cli`, then `gh auth login`                                                |
| **Claude Code** (optional)          | the AI workflow the owner uses (see _Working with Claude Code_)                                                                 | VS Code extension "Claude Code"                                                                  |

The Supabase CLI is **not** installed globally: it's a dev dependency, run as `npx supabase …`, so everyone uses the same version.

## First-time setup (about 20–30 minutes)

1. **Clone** into a folder with no spaces that isn't synced by OneDrive:
   ```powershell
   git clone https://github.com/JoshuaK-java/CostLine.git
   cd CostLine
   ```
2. **Install packages** (this also installs the git hooks):
   ```powershell
   npm install
   ```
3. **Start Docker Desktop** and wait until it says _Engine running_.
4. **Start the local Supabase stack** (the first run downloads the Docker images and takes a few minutes):
   ```powershell
   npx supabase start
   ```
5. **Create your env file** from the template, then open it:

   ```powershell
   Copy-Item .env.example .env.local
   code .env.local
   ```

   Fill in only these for local work; leave the rest empty:

   | In `.env.local`                        | Value                                                                           |
   | -------------------------------------- | ------------------------------------------------------------------------------- |
   | `NEXT_PUBLIC_SUPABASE_URL`             | `API_URL` from `npx supabase status` (`http://127.0.0.1:54321`)                 |
   | `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | `PUBLISHABLE_KEY` from `npx supabase status`                                    |
   | `SUPABASE_SECRET_KEY`                  | `SECRET_KEY` from `npx supabase status` (only needed by server-side admin code) |
   | `NEXT_PUBLIC_APP_URL`                  | `http://localhost:3000`                                                         |

   These local keys only work against the Supabase on your own PC. **Never** paste the hosted dev/prod keys here, and never commit `.env.local` (it's git-ignored).

6. **Build the local database** (all migrations + made-up seed data):
   ```powershell
   npx supabase db reset
   ```
7. **Run the app:**
   ```powershell
   npm run dev
   ```
   Open http://localhost:3000. To check the app reaches Supabase, open http://localhost:3000/supabase-check.

If something fails, see _Troubleshooting_ below.

## Everyday commands

| Command                                   | What it does                                                             |
| ----------------------------------------- | ------------------------------------------------------------------------ |
| `npm run dev`                             | start the app at http://localhost:3000                                   |
| `npm run lint`                            | ESLint                                                                   |
| `npm run format` / `npm run format:check` | Prettier: fix / only check formatting                                    |
| `npm run typecheck`                       | generate Next.js route types, then TypeScript check                      |
| `npm test`                                | unit tests (Vitest, files named `*.test.ts(x)`)                          |
| `npm run build`                           | production build (also validates env vars)                               |
| `npx supabase start` / `stop` / `status`  | local backend: start, stop (keeps data), show URLs and keys              |
| `npx supabase db reset`                   | wipe the local DB and re-run all migrations + `supabase/seed.sql`        |
| `npx supabase test db`                    | database tests (pgTAP, `supabase/tests/`)                                |
| `npx supabase migration new <name>`       | create a new migration file                                              |
| `npm run db:types`                        | regenerate `lib/database.types.ts` from the local DB (after a migration) |

Local Supabase also gives you **Studio** (database UI) at http://127.0.0.1:54323 and **Mailpit** (catches emails the app sends locally) at http://127.0.0.1:54324.

**Before opening a PR**, run what CI runs: `npm run lint`, `npm run format:check`, `npm run typecheck`, `npm test`, `npm run build` (and `npx supabase test db` if you touched `supabase/`).

## Environment variables

All variables are listed in [`.env.example`](.env.example) and validated by [`lib/env.ts`](lib/env.ts): a missing or malformed value stops `npm run dev` / `npm run build` with a message naming the variable.

- `NEXT_PUBLIC_…` values are **visible in the browser**. Only non-secret values go there.
- Everything else is **server-only**. Never read it in a Client Component.
- `NEXT_PUBLIC_…` values are baked in at **build** time: after changing one in Vercel, redeploy.

| Variable                               | Needed locally?               | Where the real value lives                                         |
| -------------------------------------- | ----------------------------- | ------------------------------------------------------------------ |
| `NEXT_PUBLIC_SUPABASE_URL`             | yes (local stack)             | Vercel: Production → prod project, Preview → dev project           |
| `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | yes (local stack)             | Vercel + vault (`CostLine – Supabase dev/prod keys`)               |
| `SUPABASE_SECRET_KEY`                  | only for admin code           | Vercel (type Secret) + vault                                       |
| `NEXT_PUBLIC_APP_URL`                  | `http://localhost:3000`       | Vercel (Production)                                                |
| `NEXT_PUBLIC_SENTRY_DSN`               | optional (empty = Sentry off) | Vercel + Sentry project settings                                   |
| `SENTRY_AUTH_TOKEN`                    | no                            | Vercel only (type Secret) + vault `CostLine – Sentry [auth token]` |
| `NEXT_PUBLIC_VERCEL_ENV`               | no                            | set automatically by Vercel                                        |

**Adding a variable:** put it in `.env.example` and the schema in `lib/env.ts` **in the same PR**, then add the real value in Vercel and the vault (the owner does those).

Secrets live only in `.env.local` (your PC), Vercel, GitHub Actions secrets and the vault (Apple Passwords, shared group _CostLine_). Never in the repo, YouTrack, GitHub comments or chats.

## How work is done

1. **Pick a card** in YouTrack (current sprint) and read it: _Why · Before you start · Steps · Done when · Watch out for · Document_. Set its Stage to **Develop**.
2. **Branch** from an up-to-date `main`:
   ```powershell
   git switch main
   git pull
   git switch -c feature/CL-123-short-name   # or fix/, chore/, docs/
   ```
3. **Commit** with the card ID first: `git commit -m "CL-123 Add quick add screen"`.
   The **pre-commit hook** runs ESLint + Prettier on the staged files and **gitleaks** (blocks anything that looks like a secret).
4. **Push and open a PR** titled like the commit. Fill in the PR template and link the card (`Closes https://costline.youtrack.cloud/issue/CL-123`).
5. **Checks must be green** (required on `main`): `gitleaks`, `lint-and-test`, `db-tests`. Vercel also builds a preview.
6. **The owner reviews and squash-merges.** Nobody pushes to `main` directly. Card Stage: Develop → **Review** (PR open) → **Done** (merged).
7. **Docs:** do what the card's _Document_ section asks. Code-coupled docs (this README, `docs/adr/`, `docs/runbooks/`, `.env.example`) change in the same PR; the build story goes in the YouTrack Knowledge Base.

Full naming rules: [CONTRIBUTING.md](CONTRIBUTING.md).

**Public repo:** never commit secrets, `.env*` files (except `.env.example`) or real data (receipts, Excel exports, Gents Home files, real screenshots). Seed data and screenshots use made-up data only.

### Database changes

Every schema change is a migration in `supabase/migrations/`. Never change the hosted databases in the Supabase dashboard.

```powershell
npx supabase migration new add_something   # creates supabase/migrations/<timestamp>_add_something.sql
# write the SQL
npx supabase db reset                      # apply locally
npx supabase test db                       # database tests
npm run db:types                           # refresh TypeScript types
```

After the PR is merged, the **`migrate`** GitHub Action applies it to the **dev** project automatically and then waits for the owner to approve **prod**. Never edit a migration that's already merged; write a new one. Rules and the _safe order_ for approving prod: [docs/runbooks/migrations.md](docs/runbooks/migrations.md).

## Deploys and environments

| Where               | App                                                                   | Database                  |
| ------------------- | --------------------------------------------------------------------- | ------------------------- |
| Local               | `npm run dev` → http://localhost:3000                                 | local Supabase in Docker  |
| Preview (every PR)  | Vercel preview URL (in the PR's Vercel comment; needs a Vercel login) | Supabase **dev** project  |
| Production (`main`) | https://costline-psi.vercel.app                                       | Supabase **prod** project |

- Merging to `main` deploys production automatically (Vercel).
- Migrations: GitHub Actions `migrate` (dev automatically, prod after approval).
- Errors from production and previews go to **Sentry** (org/project `costline`), tagged by environment. No Session Replay and no personal data.
- Dependency updates: **Dependabot** opens PRs every Monday (`dependencies` label). Merge them when the checks are green; read the release notes first for major versions.

## Working with Claude Code (optional)

The owner works with Claude Code in VS Code. The rules it follows are in the repo, so it behaves the same for everyone:

- [`AGENTS.md`](AGENTS.md) (loaded through `CLAUDE.md`): conventions, what the AI may and may not do. It writes code and opens PRs; anything in an outside service (Vercel, Supabase dashboards, GitHub settings, accounts, real keys) goes to `TODO.md` for a human.
- [`.claude/settings.json`](.claude/settings.json): shared permissions, e.g. never push to `main`, never merge, never run the Supabase CLI against the hosted projects, never read `.env` files.
- **`/work-on CL-xx`** (or `/work-on next`): runs a card end to end: branch, change, checks, PR, docs, card to Review. See [`.claude/skills/work-on/SKILL.md`](.claude/skills/work-on/SKILL.md).
- **`/autopilot <sprint> [until <sprint>]`**: works through cards sprint after sprint without stopping, merging each card into an `auto/sprint-xx` integration branch (never `main`) and leaving every card in Review. The owner reviews the draft integration PR and merges it into `main`. See [`.claude/skills/autopilot/SKILL.md`](.claude/skills/autopilot/SKILL.md).
- **`TODO.md`** (git-ignored, in the repo root): steps the AI couldn't do, with exact instructions for a human.
- **Time tracking:** `/work-on` logs the AI's working time on each card as YouTrack work items, per work type (Investigation, Implementation, Testing, Documentation, Development). It keeps its timing marks in the git-ignored `.worklog/` folder.
- Personal Claude settings go in `.claude/settings.local.json` (git-ignored).

## Project structure

```
app/                 Next.js routes (App Router): (app)/ signed-in screens, (auth)/ sign-in
components/          UI components (shadcn/ui in components/ui/)
lib/                 env validation (env.ts), Supabase clients, Sentry settings, helpers
supabase/
  config.jsonc       local stack config
  migrations/        every schema change (SQL)
  seed.sql           local seed data (made-up only)
  tests/             database / RLS tests (pgTAP)
docs/
  requirements.md    Release 1 requirements (v1.0, scope frozen)
  design.md          technical design: architecture, data model, RLS, sync, files
  database.md        what the migrations have built so far: tables, RLS, tests
  entitlements.md    plans × feature keys and limits
  adr/               architecture decision records
  runbooks/          how-tos (migrations)
.github/workflows/   CI: ci (lint-and-test), db-tests, secret-scan (gitleaks), migrate
proxy.ts             runs before each request (Supabase session refresh)
instrumentation*.ts  Sentry setup (with sentry.server/edge.config.ts)
```

## Troubleshooting

| Problem                                                                    | Fix                                                                                                                                              |
| -------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ |
| `failed to connect to the docker API … dockerDesktopLinuxEngine`           | Docker Desktop isn't running. Start it, wait for _Engine running_, try again.                                                                    |
| `npm run dev` / `build` stops with **Invalid environment variables**       | The message names the variable. Check `.env.local` (step 5 of setup); values come from `npx supabase status`.                                    |
| Commit fails with **gitleaks is not installed**                            | `winget install Gitleaks.Gitleaks`, open a new terminal, commit again.                                                                           |
| Commit fails with a gitleaks **finding**                                   | Something looks like a secret. Remove it (use `.env.local`). For fake values in CI files, use a low-entropy dummy like `xxxx…`.                  |
| `npm run typecheck` error about a missing `…/page.js` in `.next/dev/types` | Stale generated types after deleting a page: delete the `.next/dev/types` folder.                                                                |
| `/supabase-check` can't reach Supabase                                     | `npx supabase status`: is the stack running? Do the URL and key in `.env.local` match?                                                           |
| A page you expect doesn't exist                                            | Check your branch (`git branch --show-current`); new pages may only exist on a PR branch.                                                        |
| Port 54321–54324 already in use                                            | Another Supabase stack is running (e.g. from a second copy of the repo): run `npx supabase stop` in that folder, then `npx supabase start` here. |

## Project docs

- [`CONTRIBUTING.md`](CONTRIBUTING.md): branch, commit and PR naming.
- [`docs/requirements.md`](docs/requirements.md): what Release 1 must do (v1.0, scope frozen; changes need a Decision log entry).
- [`docs/design.md`](docs/design.md): technical design (architecture, tables, security rules, offline sync, files, totals). Start here before changing the database.
- [`docs/database.md`](docs/database.md): the tables that exist today, one line each, plus how RLS and the database tests are set up.
- [`docs/entitlements.md`](docs/entitlements.md): plans, feature keys and limits (what each plan includes).
- [`docs/adr/`](docs/adr/README.md): architecture decision records (why the big technical choices were made).
- [`docs/runbooks/`](docs/runbooks/): how-tos, e.g. [database migrations](docs/runbooks/migrations.md).
- YouTrack Knowledge Base → _CostLine Build Docs_: project context, setup guides per service, decision log, sprint notes.

No license: all rights reserved.
