---
name: autopilot
description: Work through CostLine YouTrack cards sprint after sprint without stopping, merging each finished card into an integration branch (never main) for the owner to review later. Use when the owner types /autopilot <start sprint> [until <end sprint>].
argument-hint: "<start sprint> [until <end sprint>]"
disable-model-invocation: true
---

# /autopilot

Arguments: `$ARGUMENTS`

The rules in `AGENTS.md` (conventions, outside services → `TODO.md`, never-do list, `TODO.md` rules) and the naming in `CONTRIBUTING.md` apply to every step below, with **one exception**: this skill merges card PRs into its own **integration branch** (`auto/…`). It never merges into, pushes to or opens anything that deploys `main`. Getting the work into `main` (and so into production) stays with the owner.

The aim is to get as much done as possible without waiting on the owner. Don't stop to ask questions: when something needs the owner, log it in `TODO.md` and keep going with the next thing.

## Time tracking (every card)

Log the AI's working time on each card in YouTrack exactly as `/work-on` does: read the **Time tracking** section of `.claude/skills/work-on/SKILL.md` at the start of the run and follow it (work types, `.worklog/CL-xx.tsv` marks, the `awk` total, one `log_work` per type, rename to `.logged`). Differences for `/autopilot`:

- `description`: `Claude (/autopilot): <what was done in this type>`.
- Merging into the integration branch, resolving conflicts and updating the integration PR count as `Development`.
- Put a `Wait` mark before every `gh pr checks --watch` and before pausing on anything that isn't active work.
- **Log** when the card leaves your hands: hand-over (step 6), a card left with failing checks (step 5), or a card logged as owner-only work (step 3).
- **Interrupted run:** if an unlogged `.worklog/CL-xx.tsv` exists when you resume a card, the session ended at an unknown time. Append a `Stop` mark with the **same timestamp as its last mark** (so the gap isn't counted), log it, then start a new file.

## 0. Parse the arguments

- `<start sprint>` (required): the sprint to start in, e.g. `01` or `Sprint 01`.
- `until <end sprint>` (optional): stop **before** this sprint. Its cards are **not** done. Example: `/autopilot 01 until 04` does Sprints 01, 02 and 03.
- No end sprint: keep going through every later sprint until there are no cards left, or the session runs out.
- No arguments: ask for the start sprint and stop.

## 1. Sync and set up the integration branch

1. `git switch main`, `git pull`, then `git status --short`. If the working tree isn't clean, **stop** and tell the owner which files are changed. Don't stash, reset or commit them.
2. Integration branch: `auto/sprint-<start>` (e.g. `auto/sprint-01`).
   - If it exists on `origin` (an earlier run): `git switch auto/sprint-<start>`, `git pull`, then `git merge main` to pick up anything the owner merged since, and push. If that merge conflicts, **stop** and tell the owner.
   - Otherwise: create it from `main` and `git push -u origin auto/sprint-<start>`.
3. Make sure an **integration PR** exists: `auto/sprint-<start>` → `main`, title `Autopilot: Sprint <start> onward`, opened as a **draft** (`gh pr create --draft --base main`). Its body lists the cards merged so far (step 6). Never mark it ready and never merge it.

## 2. Read the project context

YouTrack article **CL-A-25** "Project context".

## 3. Resume and pick the next card

**Resume first.** Cards tagged `claude` in Stage **Develop** were left half-done by an interrupted run. Close their old time marks first (_Time tracking_ → interrupted run). For each: if its card branch and PR exist, continue from step 5; otherwise start it again at step 4.

**Then pick the next card**, sprint by sprint from the start sprint, stopping before the end sprint:

1. Read the sprint notes: Knowledge Base → _Sprint notes_ (CL-A-2) → the child page for that sprint. Use its card list and **Suggested order** if there is one.
2. Read the card: Why, Before you start, Steps, Done when, Watch out for, Document.
3. Skip a card, and note why for the final report, when:
   - its Stage is already **Review** or **Done**;
   - a prerequisite card is not Done, not in Review, and not merged into the integration branch (e.g. it was skipped or is blocked). Prerequisites that are in Review or merged into the integration branch **are fine**: this skill doesn't wait for the owner to merge;
   - the card is **entirely** outside-service work (see _What the agent leaves to the owner_). Log its steps in `TODO.md`, add the tag `needs-human`, leave its Stage alone;
   - it already failed in this run (step 5).
4. When a sprint has no cards left that can be done, move to the next sprint (unless it's the end sprint).

## 4. Do the card

1. Set the card's Stage to **Develop**, add the tag `claude`, and start its time marks (`Investigation`, see _Time tracking_). Add a mark whenever the kind of work changes.
2. From an up-to-date integration branch (`git switch auto/sprint-<start>`, `git pull`): `git switch -c <type>/CL-xx-<short-name>`, with a type from `CONTRIBUTING.md` and a lowercase kebab-case short-name.
3. Read the files the change touches before editing them. For Next.js code, check the docs in `node_modules/next/dist/docs/` (see `AGENTS.md`).
4. **Database cards** (anything in `supabase/`): read `docs/runbooks/migrations.md` first and follow its rules. Local workflow only: `migration new`, write the SQL, `npx supabase db reset`, `npx supabase test db`. Never run `--remote` commands. Migrations only reach the hosted projects when the owner merges the integration PR into `main`, so add to `TODO.md` and the card comment: when to approve the `prod` job of **Actions → migrate**, following the runbook's **safe order**.
5. Make the change, following the card's **Steps**. Steps for the owner go to `TODO.md` (step 7); carry on with the code part.
6. **Open questions the card leaves to the owner** (naming, wording, small design or product choices): pick the most sensible option that is easy to change later, write it in the PR body and the card comment under **Decisions to check**, and keep going. Only stop the card if the choice is expensive or hard to undo (see _What the agent leaves to the owner_).
7. Run the checks and fix what fails:
   - `npm run lint`
   - `npm run typecheck`
   - `npm run format:check` (run `npm run format` to fix formatting)
   - `npm run build`
   - `npm test`
   - database cards: `npx supabase db reset` and `npx supabase test db` (needs Docker Desktop running)
8. Commit with a message that starts with the card ID: `CL-xx <what changed>`.
9. `git push -u origin <branch>`.
10. Open the PR **into the integration branch**: `gh pr create --base auto/sprint-<start>`:
    - title `CL-xx <summary>`;
    - body = `.github/pull_request_template.md` filled in: `Closes https://costline.youtrack.cloud/issue/CL-xx`, what changed, **Decisions to check**, the checklist ticked honestly, and anything left in `TODO.md`.

## 5. Checks, then merge into the integration branch

1. `gh pr checks <pr> --watch`. Required: `gitleaks`, `lint-and-test`, `db-tests`. A Vercel preview that fails only because of the daily deployment limit doesn't count as a failure; note it in the PR.
2. If a required check fails: read the log (`gh run view <run-id> --log-failed`), fix, commit, push. **At most 2 fix attempts.** If it still fails: leave the PR **open and unmerged**, log it in `TODO.md` (_Why:_ "failed twice" + error summary), set the card to **Review** with tag `needs-human`, and move on. Cards that depend on it are skipped.
3. When the required checks are green, merge locally (`gh pr merge` is blocked in `.claude/settings.json`; GitHub marks the PR merged when its commits reach the base branch):
   ```bash
   git switch auto/sprint-<start>
   git pull
   git merge --no-ff <type>/CL-xx-<short-name> -m "CL-xx <summary> (#<pr>)"
   git push
   ```
   If the merge conflicts, resolve it on the card branch (`git switch <card branch>`, `git merge auto/sprint-<start>`, fix, run the checks again, push), then retry. Never force-push.
4. Check that `gh pr view <pr>` shows **MERGED**.

## 6. Docs and hand over

1. Do what the card's **Document** section asks:
   - Repo docs (README, `docs/adr/`, `docs/runbooks/`, `.env.example`) go **in the card's PR**.
   - YouTrack docs: Setup guides, Decision log (CL-A-4), Problems & fixes (CL-A-5), plus a line under **Log** in the sprint notes: `YYYY-MM-DD CL-xx <what was done> (PR #n, merged into auto/sprint-<start>, in Review)`.
   - Refer to secrets by their vault entry name (`CostLine – <Service> [<what>]`).
2. Set the card's Stage to **Review**, even though its PR is merged: the owner still reviews it. Never set **Done**.
3. Comment on the card: PR link, what changed, **Decisions to check**, what to look at when reviewing, and any `TODO.md` items for it.
4. Add the card to the integration PR's body: `- [ ] CL-xx <title> (#pr)`, plus a short line for migrations or `TODO.md` items.
5. Go back to step 3 for the next card.

## 7. When something can't be finished

Log it exactly as `AGENTS.md` → _TODO.md rules_ describes: an entry in `TODO.md`, the same note as a comment on the card, and the tag `needs-human`. Then carry on with the rest of the card, or the next card.

## What the agent leaves to the owner

Everything below goes to `TODO.md` instead of being done. The rest of the work on the cards (code, tests, migrations, docs, config files in the repo) is the agent's job.

- **Outside services** (see `AGENTS.md`): creating or signing in to accounts, accepting terms, paying or changing plans, real keys and secrets, settings in Vercel, the hosted Supabase dashboards, GitHub settings, Google Cloud, Apple Developer, Sentry, the email provider, the vault.
- **Production:** anything in `main`. No merging the integration PR, no approving the `prod` migration job, no deploys.
- **Expensive or hard-to-undo decisions:** choosing a paid service or plan, a change to the data model that would need a destructive migration later, anything legal or privacy-related (terms, privacy policy text, what personal data is stored). Note the options and a recommendation in `TODO.md`.
- **Testing that needs a person:** checking on a real phone, signing in with a real Google/Apple account, real email delivery, App Store or TestFlight builds.
- **Real data:** never use real receipts, exports or screenshots; use made-up sample data.
- **Project management:** no new, deleted or re-scoped cards, no sprint changes, no Knowledge Base edits beyond what a card's **Document** section asks. Suggest them in the final report instead.
- **Guardrails:** don't weaken CI checks, required checks, `.claude/settings.json` or `AGENTS.md` to get a card through.

## 8. When to stop

Keep going until:

- the next card would be in the **end sprint**, or there are no cards left;
- every remaining card is skipped or blocked;
- the owner says stop; or
- the session runs out. Because every card is merged, commented on and listed in the integration PR as soon as it's done, a run that's cut off loses at most the card in progress; the next `/autopilot` run resumes it (step 3).

## 9. Final report

End with a short summary for the owner:

- the integration PR link and the cards merged into it (PR links);
- time logged per card (minutes per work type);
- cards left with an open PR (failed checks) and why;
- cards skipped and why;
- **Decisions to check**, collected from all cards;
- new `TODO.md` items, and which migrations need a `prod` approval after the integration PR is merged (in safe order);
- suggested card or sprint changes.
