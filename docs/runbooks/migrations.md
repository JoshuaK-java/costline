# Database migrations

A **migration** is a SQL file in `supabase/migrations/` that changes the database (create a table, add a column, add a security rule). Every database change goes through a migration in git, so local, dev and prod stay identical and can be rebuilt from scratch.

## Rules

1. **Never change the hosted database by clicking in the Supabase dashboard.** Tables, columns, policies and functions are changed only by migrations.
2. **One migration per logical change**, with a clear name: `create_spaces`, `add_rls_transactions`.
3. **Never edit a migration that's already been pushed.** Write a new one that makes the change instead.
4. **Test locally with `npx supabase db reset` before pushing.**
5. **Prod gets migrations only through CI with approval** (CL-70). Never run `db push` against prod by hand.

## Workflow

```bash
npx supabase migration new <name>   # creates supabase/migrations/<timestamp>_<name>.sql
# write the SQL in that file
npx supabase db reset               # rebuild the local DB from all migrations + seed
npx supabase test db                # database tests (also run in CI as `db-tests`)
```

Then open a PR as usual. **You don't push migrations by hand any more** (CL-70):

1. Merge the PR. Because it changes `supabase/migrations/`, the **`migrate`** workflow starts (GitHub → **Actions → migrate**).
2. Job **`dev`** runs straight away and applies the new migration(s) to `costline-dev`. Its log shows `migration list` before and after.
3. Job **`prod`** shows **Waiting for review**. When the app code that needs the change is ready (see _Safe order_ below): **Review deployments → tick `production` → Approve and deploy**. It applies the same migration(s) to `costline-prod`.
4. Check in the Supabase dashboard → **Database → Migrations** that both projects list the new migration.

You can also start it by hand: **Actions → migrate → Run workflow** (branch `main`). It only ever runs from `main`.

**If `dev` fails:** don't approve `prod`. Fix the problem with a **new** migration in a new PR (never edit the one that failed if dev already recorded it). The `prod` job never runs after a failed `dev`.

**Only if CI is broken** and dev must be updated anyway, the owner can push to dev by hand (`npx supabase link --project-ref <dev ref>`, then `npx supabase db push --remote`). Never to prod (rule 5).

- Supabase CLI 3.x targets the **local** database by default. Without `--remote`, `db push` and `migration list` never touch a hosted project.
- `db reset` **deletes all local data**. That's intended; seed data refills it.
- Migrations run in filename (timestamp) order.
- `db push` lists the migrations it will run and asks for confirmation.

## Safe order (approving prod)

Production code (from `main`) and the prod database change at different moments: Vercel deploys the code within minutes of a merge, while prod migrations wait for your approval. So every change must work with **both** the old and the new schema for a while:

- **Adding** (table, column, policy): migration first, then code that uses it. Approve `prod` **before or right after** the code that needs it goes live, and make new columns nullable or give them a default, so old code keeps working.
- **Removing or renaming**: two steps. First ship code that no longer uses the old column/table (and, for a rename, add the new one and copy data). Only in a **later** PR, remove the old one.
- **Never** approve a prod migration that breaks the code currently live in production.

## Which secrets each job uses

| Job    | Token / password                                                                                  | Where they live                                                                                                                       |
| ------ | ------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| `dev`  | `SUPABASE_ACCESS_TOKEN_DEV`, `SUPABASE_DB_PASSWORD_DEV`, `SUPABASE_PROJECT_REF_DEV` (variable)    | repository secrets/variables                                                                                                          |
| `prod` | `SUPABASE_ACCESS_TOKEN_PROD`, `SUPABASE_DB_PASSWORD_PROD`; `SUPABASE_PROJECT_REF_PROD` (variable) | token + password: secrets of the **`production` environment** (approval required, `main` only); ref: repository variable (not secret) |

Never reference the `_PROD` secrets in a job without `environment: production`: they'd be empty, and moving them to repository secrets would remove the approval step (CL-60).

## Changed something in the dashboard by mistake?

Turn the difference into a migration file, check it, and commit it:

```bash
npx supabase db diff -f fix_name            # change made in local Studio
npx supabase db diff --remote -f fix_name   # change made on the hosted dev project
```

Without `--remote`, `db diff` compares the **local** database with the migrations, so it won't see a change made on the hosted project.
