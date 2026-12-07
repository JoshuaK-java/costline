---
name: work-on
description: Work through CostLine YouTrack cards end to end (read context, branch, change, checks, PR, docs, card to Review). Use when the owner types /work-on CL-xx, /work-on CL-xx CL-yy, or /work-on next.
argument-hint: "CL-xx [CL-yy …] | next  [max N]"
disable-model-invocation: true
---

# /work-on

Arguments: `$ARGUMENTS`

The rules in `AGENTS.md` (conventions, outside services → `TODO.md`, never-do list, `TODO.md` rules) and the naming in `CONTRIBUTING.md` apply to every step below. This file only adds the workflow.

## Time tracking (every card, every run)

Log the AI's own working time on each card in YouTrack as **work items**, split by work type, so the card's _Spent time_ shows what the work cost. Only active work counts: not waiting for CI, the owner, or a merge.

**Work types** (project CL time-tracking settings; use exactly these names):

| Work type        | Use it for                                                                                           |
| ---------------- | ---------------------------------------------------------------------------------------------------- |
| `Investigation`  | reading the card, context, sprint notes and code; checking docs; figuring out why something fails    |
| `Implementation` | writing or changing code, config, workflows, migrations, SQL                                         |
| `Testing`        | running checks and tests (local and CI results), fresh-clone or manual tests, fixing what they catch |
| `Documentation`  | README, runbooks, ADRs, `.env.example`, Knowledge Base pages, sprint notes, card comments, `TODO.md` |
| `Development`    | git and PR work: branch, commit, push, PR body, rebases, review follow-ups                           |

**Measure** with marks in a git-ignored file, one per card (`.worklog/` is in `.gitignore`):

```bash
mkdir -p .worklog
printf '%s\t%s\n' "$(date +%s)" Investigation >> .worklog/CL-xx.tsv   # when you start, and on every switch of work type
printf '%s\t%s\n' "$(date +%s)" Wait >> .worklog/CL-xx.tsv            # before waiting (gh pr checks --watch, waiting for the owner)
printf '%s\t%s\n' "$(date +%s)" Stop >> .worklog/CL-xx.tsv            # when you're done with the card for now
```

Each segment runs from one mark to the next; `Wait` and `Stop` segments don't count.

**Log** when you stop working on the card in this run (hand-over in step 8, close-out in step 3, a blocked card in step 7, or extra fixes after a review). Add the `Stop` mark, then total the minutes per type:

```bash
awk -F'\t' 'NR>1 && p!="Wait" && p!="Stop" {s[p]+=$(1)-t} {t=$(1); p=$(2)} END {for (k in s) printf "%s\t%d\n", k, (s[k]+30)/60}' .worklog/CL-xx.tsv
```

(Fields are written `$(1)`, `$(2)` on purpose: when this skill loads, `$` followed by a digit is replaced by the skill's arguments, so `$1` would break the command.)

For each type with **1 minute or more**, call YouTrack `log_work` once:

- `issueId`: the card; `workType`: the type; `durationMinutes`: the total; `date`: today;
- `description`: `Claude (/work-on): <what was done in this type>`. Work items show the owner's account (the connector logs in as them), so the description says the AI did it.

Then rename the file so it can't be logged twice: `mv .worklog/CL-xx.tsv .worklog/CL-xx.$(date +%Y%m%d-%H%M%S).logged`.

**Coming back to a card** (fixes, close-out, more work) starts a new `.worklog/CL-xx.tsv`, and logs **new** work items when done; YouTrack adds them to _Spent time_. Never edit or delete earlier work items.

## 0. Parse the arguments

- `CL-xx` (one or more): do those cards, in the order given unless the sprint notes' suggested order says otherwise.
- `next`: pick cards from the **current sprint** (step 3).
- `max N`: stop after **N** cards or **N** open PRs from this run, whichever comes first. Default **3**.
- No arguments: ask which card(s) to work on and stop.

**Current sprint** = the earliest sprint (Sprint 00, 01, …) that still has cards not in Done, unless the owner names a sprint. Don't go by today's date: setup cards often carry past the sprint's end.

## 1. Sync

1. `git switch main`
2. `git pull`
3. `git status --short`. If the working tree isn't clean, **stop** and tell the owner which files are changed. Don't stash, reset or commit them.

## 2. Read the project context

YouTrack article **CL-A-25** "Project context".

## 3. Finish earlier work, then pick cards

**First, close out the previous run.** Find cards in Stage **Review** that this workflow worked on (they have a PR comment from an earlier run):

- PR merged (`gh pr list --state merged --search "CL-xx"`) and **no open `TODO.md` items** for the card → set Stage **Done**, tick its "Done when" boxes that the merged work covers, and tick it in the sprint notes. Track and log the close-out time like any other work on the card (see _Time tracking_; usually `Investigation` + `Documentation`).
- PR merged but `TODO.md` still has items for it → leave it in Review and list it in the final report.
- PR still open → leave it; it counts towards the open-PR limit.

**Then pick the cards for this run.**

1. Read the card (`CL-xx`): Why, Before you start, Steps, Done when, Watch out for, Document.
2. Read the **sprint notes** for the card's sprint: Knowledge Base → _Sprint notes_ (CL-A-2) → the child page for that sprint (e.g. "Sprint 00 — Project setup"). Use its card list and **Suggested order** if there is one.
3. Skip a card, and say why, when:
   - its Stage is already Done or Review;
   - a **"Before you start"** item or prerequisite card isn't Done, or its PR isn't merged into `main` yet ("waiting for you to merge CL-yy"). Never branch on top of unmerged work;
   - it's not in the current sprint and the owner didn't name it.
4. Prefer cards that don't depend on each other.

## 4. Do the card

1. Set the card's Stage to **Develop**, add the tag `claude` (marks cards the AI worked on), and start its time marks (`Investigation`, see _Time tracking_). Add a mark whenever the kind of work changes.
2. From an up-to-date `main`: `git switch -c <type>/CL-xx-<short-name>`, with a type from `CONTRIBUTING.md` and a lowercase kebab-case short-name.
3. Read the files the change touches before editing them. For Next.js code, check the docs in `node_modules/next/dist/docs/` (see `AGENTS.md`).
4. **Database cards** (anything in `supabase/`): read `docs/runbooks/migrations.md` first and follow its rules. Do only the **local** part of its workflow: `migration new`, write the SQL, `npx supabase db reset`, `npx supabase test db`. Never run `--remote` commands (`db push`, `db diff`, `migration list`): migrations reach the hosted projects only through the `migrate` workflow after the owner merges (CL-70). For a PR that adds a migration, put in the PR body and in `TODO.md`:
   - after merge, check **Actions → migrate**: the `dev` job must be green;
   - when to approve the `prod` job, following the runbook's **safe order** (e.g. "approve right after merging" for an additive change; for a remove/rename, say which later PR must ship first).
5. Make the change, following the card's **Steps**. Steps in an outside service, or that need a real key, an account or a decision from the owner, go to `TODO.md` (step 7); carry on with the code part.
6. Run the checks and fix what fails:
   - `npm run lint`
   - `npm run typecheck`
   - `npm run format:check` (run `npm run format` to fix formatting)
   - `npm run build`
   - `npm test`
   - database cards: `npx supabase db reset` and `npx supabase test db` (pgTAP/RLS tests in `supabase/tests/`; needs Docker Desktop running)
7. Commit with a message that starts with the card ID: `CL-xx <what changed>`.
8. `git push -u origin <branch>`.
9. Open the PR with `gh pr create`:
   - title `CL-xx <summary>`;
   - body = `.github/pull_request_template.md` filled in: `Closes https://costline.youtrack.cloud/issue/CL-xx`, what changed, the checklist ticked honestly (leave items unticked that don't apply), and anything left in `TODO.md`.

## 5. Wait for checks

1. Add a `Wait` mark, then `gh pr checks <pr> --watch` (required: `gitleaks`, `lint-and-test`, `db-tests`; plus the Vercel preview). Add a new work-type mark when you pick the work up again.
2. If a check fails: read the log (`gh run view <run-id> --log-failed`, or the Vercel link), fix, commit, push.
3. **At most 2 fix attempts per card.** If it still fails, log it in `TODO.md` (_Why:_ "failed twice" + error summary) and move on. This keeps well under the Vercel Hobby limit of 100 deployments/day.

## 6. Docs

Do what the card's **Document** section asks, and nothing more in the Knowledge Base:

- Repo docs (README, `docs/adr/`, `docs/runbooks/`, `.env.example`) go **in the same PR**.
- YouTrack docs: Setup guides, Decision log (CL-A-4), Problems & fixes (CL-A-5), plus a line under **Log** in the sprint notes page: `YYYY-MM-DD CL-xx <what was done> (PR #n, in Review)`.
- Refer to secrets by their vault entry name (`CostLine – <Service> [<what>]`).

## 7. When something can't be finished

Log it exactly as `AGENTS.md` → _TODO.md rules_ describes: an entry in `TODO.md`, the same note as a comment on the card, and the tag `needs-human`. Still log the time spent so far (see _Time tracking_).

## 8. Hand over

When the PR is open and its checks are green:

1. Set the card's Stage to **Review**. Never set Done here; that only happens after the owner merges (step 3 on a later run).
2. Comment on the card: PR link, what changed, what to look at when reviewing, and any `TODO.md` items for this card.
3. Leave the merge to the owner (squash-merge on GitHub).
4. Log the card's time in YouTrack (see _Time tracking_).

Then go back to `main` (`git switch main`) and continue with the next card, until:

- the `max N` limit is reached (cards done or PRs open), or
- the owner says stop, or
- every remaining card is blocked ("waiting for you to merge CL-xx").

## 9. Final report

End with a short summary for the owner:

- each card: PR link, Stage, checks status, time logged this run (per work type);
- cards skipped and why;
- new `TODO.md` items (what the owner must do by hand);
- PRs waiting for review/merge.
