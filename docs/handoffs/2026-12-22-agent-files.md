<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The files agents work by, after the two Claude articles

`AGENTS.md` went from 449 lines and 4,700 words to 267 and 3,093, with every rule kept. Nothing in `lib/` changed.

## Why

The owner's prompt (2026-12-22), which this answers:

> Please read the details provided in this link, then think about how it applies to my work, and ask one question at a
> time to tune how we work together, here is the link:
> https://claude.dev/blog/getting-the-most-out-of-opus-5-6/ and See
> https://claude.dev/blog/rethinking-claude-code-best-practices/ Audit the repo, including CLAUDE.md, skills, and all
> rules (and code comments if necessary) to make sure we are using best practices for Opus 5.6 and the latest Claude
> Code version

What the articles ask, in short: a session loads only what the code does not show, each rule with its reason; what
must hold is a deny rule, a hook or a check and not a sentence in capitals; say how much testing you want; give the
agent a way to use the app; tell a reviewer what matters.

## The structure now

| File | Holds |
|---|---|
| `CLAUDE.md` | `@AGENTS.md`, so the rules are loaded in every session and not only when one opens the file |
| `AGENTS.md` | what every task needs: a table of pointers that say when to read what, where a fix goes, tenants, the 29 hard rules, the loop, testing, commits |
| `docs/agents/working.md`, `words.md`, `generators.md` | new: what only some tasks need |
| `REVIEW.md` | new: what a reviewer reports, and what it skips |
| `.claude/skills/verify/` | new: from a fresh clone to a change used and shown, and one person refused |
| `.claude/settings.json` | deny rules (force push, hard reset, clean, stash drop, `mix hex.publish`, edits of migrations and snapshots); `gh pr merge` asks |
| `.claude/hooks/block-dangerous-git.sh` | unchanged: it refuses every push. The change that is wanted is a step for the owner, below |
| `.claude/skills/mishka-code-design/` | everything of the core's copy, Automation's own and the newest of the extensions', with no private name |
| `test/mishka_automation/agent_files_test.exs` | holds all of it |

## Old place, new place

| It was in `AGENTS.md` | It is in |
|---|---|
| Read first; Agent skills | the table of pointers |
| Layout | gone: it repeated the tree |
| Where a change goes; Tenants | the same |
| Run it: the gate, the hook of the clone, links to the owner | "Testing" and "Commits"; the steps of `mix ci` are in `docs/guardrails.md` |
| Run it: the design, the host | `docs/agents/working.md` |
| Working in parallel; Learn from the existing code; Known gaps | `docs/agents/working.md` |
| Dependencies' usage rules | rule 14 and `docs/agents/generators.md` |
| The migrations warning | one plain paragraph over the rules, with its reason, and two deny rules |
| Rules 1 to 11, 13, 14, 19, 22, 24 to 29 | the same numbers, a few words shorter |
| Rules 12, 15, 16: the commands and what to read | `docs/agents/generators.md` |
| Rule 18: the details | `docs/agents/words.md` |
| Rule 20: what to read | `docs/agents/jido.md`, "What to read" |
| Rule 23: signals and temporal resources | `docs/agents/ash.md` |
| Testing: e2e, test accounts, dev data, a new route | `docs/agents/working.md` |
| Testing: the models to copy, Insider | `docs/agents/testing.md`, `docs/agents/insider.md` |
| The shape of a commit and a PR | `docs/contracts.md`, where it already was |

## What changed in meaning

- Branches are pushed; `master` changes only through a PR (owner, 2026-12-22). Before, every push waited for the
  owner's word. The hook still refuses every push an agent makes in a session at the root of this repo.
- The full gate runs once at the end, here; the old text left the suite to CI. A passing test is not run again.
- An agent does what was asked and lists the rest; it checks another agent's report before acting on it.

## Not taken, and why

- The sandbox and cloud sessions: the work needs local Postgres, Chrome and the linked repos.
- CODEOWNERS: one person merges.
- A Stop hook: the gate takes minutes; CI holds it.
- A sweep of the comments in capitals: they are rewritten when their code is changed anyway.
- The generated list of usage rules: this repo has no `usage_rules` dependency; `docs/agents/generators.md` says where it
  goes when it comes.

## Checks

- `agent_files_test.exs` and `todo_lines_test.exs`, `mix format --check-formatted`, `mix credo --strict` on the new
  test, `mix mishka_automation.credence`, `mix ex_dna --max-clones 0`, `reuse lint`: pass. `reuse lint` was red on
  `master` for 67 older files; `REUSE.toml` names them now. The full `mix ci` was not run: nothing in `lib/` changed.
- The verify skill was followed once on port 4057 with its own database: start, seeds, the master's sign-in, a
  sample run to its card, a runner refused at `/edit`, the viewer refused, no error in the server's log. It named a
  person of an empty site; corrected.
- Not tried in that walk: the download of `deps` and the first compile from nothing (both came from a copy),
  answering the card, All sites, `site-a`'s sign-in, two tabs and phone width.

## A step for the owner: the hook

Relaxing a safety hook is the owner's own edit, so it was not made here. In `.claude/hooks/block-dangerous-git.sh`, the
line `DANGEROUS_PATTERNS=("git push" "git reset --hard" ...` becomes these two, and the rest stays:

```bash
DANGEROUS_PATTERNS=("git push( .*)? (--force|--mirror|--all|--tags|-[a-zA-Z]*f|[+])"
  "git push .*[ :/](master|main)( |$)" "git reset --hard" "git clean -fd" "git clean -f"
```

Tried on a copy: a branch's push passes; `--force`, `-f`, `-uf`, `--force-with-lease`, `+x`, `--all`, `master` and
`HEAD:master` are refused. It does not see a bare `git push` while `master` is checked out, `git -C <dir> push` or
quoted names, so `master` also needs branch protection on GitHub. In the same commit: move `git push` and
`git push -u origin feat/x` to `@allowed` in `agent_files_test.exs`, and correct the hook's row in
`docs/guardrails.md`, "Commits and pull requests" in `AGENTS.md`, "Commit" in `docs/contracts.md` and the open row in
`FRICTION.md`.

## Left

- The private extension is still named in older files: an open row in `FRICTION.md` (2026-12-22) lists them.
- The skill's copies in the core and the CMS are older than this one.
- For the owner: the hook (above) and branch protection of `master` on GitHub; Matt Pocock's skills load
  twice where the plugin is on too; medium effort for Opus 5.6.
