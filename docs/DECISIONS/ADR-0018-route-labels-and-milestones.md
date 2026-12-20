---
status: Accepted
date: 2026-12-20
deciders: Jason (2026-12-20); Claude
phase: —
---

# ADR-0018: Route labels, milestones and issue forms, because the repo is public

## Context

Each issue showed its route, `[pstack]` or `[session]`, as a title prefix, and its timing as
"(after 1.0)" in the title. The repo became public on 2026-12-19, so people outside the project
can open issues. Anyone who opens an issue sets its title, so a title prefix cannot show that a
maintainer chose the route. Outside reporters also need a clear way to report a bug and to send
server problems to Meerkat.

## Decision

The route is a GitHub label, `pstack` or `session`. Only people with triage access or higher can
set labels. Timing is a milestone: `1.0`, `1.1` or `Later`. Issue forms in
`.github/ISSUE_TEMPLATE/` (a bug report and a feature request; blank issues off) add
`needs-triage` and `bug` or `enhancement`, never a route label. A maintainer triages each
`needs-triage` issue: a route label, a milestone, then the label comes off. Next up in
`docs/PROJECT_STATE.md` keeps the order and repeats each route, and the two must match. Open
issues were relabeled on 2026-12-20; closed issues keep their old titles.

## Alternatives considered

- **A — Keep the title prefixes:** no setup, but anyone can type a prefix, and an outside title
  cannot be told from a maintainer's.
- **B — Labels only, and no route in Next up:** one copy of each route, but `/sitrep` and
  `/checkpoint` read the routes from Next up, and those skills are shared with other repos.
- **C — GitHub Projects fields for route and timing:** more structure than one maintainer needs,
  and the skills cannot read it.

## Consequences

- **Positive:** a route label always comes from a maintainer. Outside issues arrive marked and
  with the facts a fix needs. Titles are shorter.
- **Negative / trade-offs:** each route is stored twice, as a label and in Next up. An issue form
  that lists a route label in `labels:` would set it for anyone (convention, not enforced).

## Confirmation

The checkpoint facts file for moor-cat (jason-claude-skills) has a sweep rule: each issue in
Next up must carry the matching route label, and `needs-triage` issues get triaged. Manual review
of `.github/ISSUE_TEMPLATE/` when a form changes.

## Links

- Rules: CLAUDE.md, Records.
- Related ADRs: ADR-0013 (releases and tags).
