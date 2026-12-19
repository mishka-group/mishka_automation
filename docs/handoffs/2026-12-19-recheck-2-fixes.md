# Handoff: the second Chrome re-check fixed (2026-12-19)

Three problems of the owner's re-check of the e2e-lanes fixes, built on `fix/hub-key-window`
(PR #212) at f5a09449, on the local branch `fix/recheck-2` (worktree `../_auto_fix_r2`). Not
pushed. No migration, no query added.

## Done

- **Channels, the body's refusal.** `Validations.ChannelRequest` refuses a bad path and a bad body
  together, each under its field (the connection is still read only once both pass). Its four
  sentences are `dgettext_noop("errors", ...)`, which gervaz translates once where it draws
  them; the JSON example and the three placeholders are vars (`%{example}`, `%{text}`...), so
  their braces never reach the MF2 parser and no warning is logged.
- **Library, the counts.** The table lists every tool, turned off, Never and a person's too, so
  their policy can be changed. The header now says "N tools from M sources are offered on this
  site, of the L listed below", and the source pick says "Source · X offered of Y"; "All K
  sources" counts the sources listed. All from the tools the page already holds.
- **Hub, the Rules tab.** Reproduced: Clear filters (a form reset) dropped the row's `scope`,
  which the page handed as `filters`, so the read had no row and said "No rule of its own yet".
  The row is now a `fixed_filters` scope (`Hub.RowRules`).

## Open

- The Chrome check on :4030 (master and site admin) once this branch runs there.

## Gotchas

- An Ash validation's keyword error takes its vars at the top level (`example: ...`); Ash makes
  the whole keyword the vars, so a nested `vars:` is never filled (FRICTION.md, 2026-12-19).
- A table scoped to one record gets `fixed_filters`, never `filters`, when it has a filter a reader
  can clear.
