# 0001 – Record architecture decisions

Date: 2026-12-01 · Status: Accepted · Card: CL-79

## Context

Technical choices (stack, region, key types, tooling) shape the whole project, and the reasons behind them are easy to forget. The YouTrack Decision log lists every decision in one line, but it lives outside the repo and has no room for the reasoning.

## Decision

Big technical decisions get a short **Architecture Decision Record (ADR)** in `docs/adr/`:

- One Markdown file per decision, numbered `NNNN-short-title.md`, copied from [`0000-template.md`](0000-template.md).
- Listed in the [index](README.md) and linked from the YouTrack Decision log row for the same decision.
- Once **Accepted**, an ADR is not edited (typo fixes aside). To change a decision, write a new ADR and set the old one's status to `Superseded by NNNN`.
- Short: about 10–20 lines. Anything longer is a design doc, not an ADR.

## Options considered

- YouTrack Decision log only: quick to scan, but the reasons aren't next to the code and could be lost with the YouTrack site.
- ADRs in the repo (chosen): versioned with the code and reviewed in PRs.

## Consequences

Small extra step for big decisions. The Decision log stays the quick list; ADRs hold the reasoning.
