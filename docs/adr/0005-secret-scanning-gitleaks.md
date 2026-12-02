# 0005 – Secret scanning: GitHub + gitleaks

Date: 2026-11-25 · Status: Accepted · Card: CL-37

## Context

The repo is public. A leaked Supabase secret key gives full access to the data, and bots copy keys from public repos within minutes, so a leak has to be stopped **before** it's pushed.

## Decision

Two layers:

1. **GitHub secret scanning + push protection** (free on public repos).
2. **gitleaks** on every commit (husky pre-commit hook) and on every PR (`secret-scan` workflow, required check `gitleaks`). `.gitleaks.toml` adds a rule for Supabase `sb_secret_…` keys. The hook **stops the commit** if gitleaks isn't installed instead of skipping the check.

## Options considered

- GitHub scanning only: free here, but it only knows GitHub partners' key formats and missed Supabase's new keys in testing, and it runs after the push.
- gitleaks only: local and customizable, but nothing on GitHub's side if the hook is skipped.
- Both (chosen).

## Consequences

Every developer must install gitleaks (README prerequisites). Low-entropy dummy values are needed for fake keys in CI files (e.g. all `x`). If the repo becomes private, GitHub scanning needs paid Secret Protection, and gitleaks becomes the main check.
