# Contracts: fixed output shapes

Any agent working here reports in these shapes. "The author" writes; "a separate reviewer" checks.

## Task report (the message that ends a task)

- A title line with ✅ and 3 or 4 lines: what it is, why, where (commit or PR).
- A tree of what changed: added ✚, changed ✎, removed ✖, one short comment each.
- A checks table: each check and its result.
- Decided: choices made without asking, with the reason.
- Your to-do: only what blocks, or a fact only the owner has.
- A stage table (✅ 🔄 ⏳ ❓ ⏸️) only in the message that ends a task.

## Commit

`type(scope): what the code now does`, related files only, staged by path. No step numbers, tool
names or "findings". Branches are pushed, `master` changes only through a PR, and nobody
force-pushes (owner, 2026-12-22); a push the git hook refuses is handed to the owner.

## Pull request

One open PR per repo; each task is a commit in it. Title in commit style. Body:

1. `## 👀 At a glance`: a Mermaid diagram (before and after, or the flow) with emojis.
2. One row per problem: Before / Now / Test it (the fastest check and the expected result).
3. Where it helps, the change shown small: a diff sketch or a tree with one line each.
4. One checks line, then `Fixes #N` or `Part of #N`.

Only the owner merges.

## Labels, milestones and what blocks what (every issue and every PR)

GitHub is the plan's history, so every issue and PR carries it, set when it is opened, not later:

- **Labels**: only the repository's existing labels (`gh label list`); never invent one. The kind
  (`enhancement`, `bug`, `documentation`, `question`) and the triage state (`needs-triage`,
  `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`; see `docs/agents/triage-labels.md`).
  A missing label is asked for, not created.
- **Milestone**: the version it ships in, from the existing milestones
  (`gh api "repos/<owner>/<repo>/milestones?state=all"`). The first PR, #88, is `0.0.1`. A new
  version's milestone is created only when the owner names that version. A PR takes the milestone
  of the issue it closes.
- **What blocks what**: when an issue cannot start before another, it is written in the body
  (`Blocked by #N`) **and** set on GitHub as a dependency, so both views agree:

      id=$(gh api repos/<owner>/<repo>/issues/<blocker> --jq .id)
      gh api repos/<owner>/<repo>/issues/<blocked>/dependencies/blocked_by -F issue_id=$id

  A step of a larger issue is a sub-issue of it on GitHub
  (`gh api repos/<owner>/<repo>/issues/<parent>/sub_issues -F sub_issue_id=<child id>`), besides
  `Part of #N` in the body.
- **History**: one commit per task, `type(scope): what the code now does`; a PR's body names its
  issue (`Fixes #N` / `Part of #N`); a merged PR leaves its milestone and labels in place; a changed
  decision is written on the issue as a dated comment, never by rewriting the old text.
- `gh pr edit` fails on this repository (Projects classic); set a PR's milestone and labels through
  REST: `gh api -X PATCH repos/<owner>/<repo>/issues/<pr> -F milestone=<number> -f "labels[]=<name>"`.

## Issue

Title `<Area>: <what a person can do when it is done>`. Body: `Part of #N`, the goal in one or two
lines, steps as checkboxes, and `Done when` checkboxes (each a test, a log line or a picture). A
library bug: example code in a fenced block, the workaround used today, one `Done when` line.

## Handoff

`docs/handoffs/YYYY-MM-DD-<task-slug>.md`, written with the `writing-for-agents` skill:

- Done: commits and PRs.
- Checks: each one with its result.
- Guessed: links to the `FRICTION.md` rows.
- Next.
- Questions for the owner.
