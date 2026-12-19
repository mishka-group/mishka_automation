# Handoff: the e2e-lanes findings fixed (2026-12-19)

Six findings of the e2e-lanes Part 2 pass (F3, F4, F5, F7, F8, F9) and the small F10 polish, built
on `fix/hub-key-window` (PR #212) at fa0f9550, on the local branch `fix/e2e-lanes` (worktree
`../_auto_fix_e2e`). Not pushed. F6 and F11 are by design and left as they are. No migration.

## Done

- **F3, channels.** "N workflows send through this channel" is one MF2 plural message
  (`Validations.ChannelUnused`): "1 workflow sends … Change its steps first."
- **F4, channels.** The body field's placeholder is a function, so gervaz hands the JSON example
  to the page as it is instead of through the backend, which parsed it as MF2 and logged a warning
  at every drawer open (`Fragments.ChannelAdmin`).
- **F5, hub.** `Facts.servers/2` returns `off_tools` (`%{name, why}`; `:off`, `:never`, or
  `:nowhere` on All sites) from the tools it already holds and the settings in memory: no query.
  The row's "N turned off" is a `<details>` listing the first eight with why, then a link to the
  Library; the health pill's title names the first five (`ServerCells`).
- **F7, library.** Every way back that drops the words (`clear_q`, `clear_steps`, `clear_tools`,
  `clear_skills`) also puts `q: nil` into the search form with
  `MishkaGervaz.Form.Web.Live.put_values/2`: a dirty gervaz form ignores new `defaults`.
- **F8, projects.** "What it is for" suggests "What the workflows in it are for".
- **F9, people.** A role row has **Take this role away** (`remove_role`): it asks with `Ask.ask/4`
  running a function (so the event name cannot skip the question), takes the role through
  `Scope.destroy(member, :remove, actor)` (`:master_remove` for a master), keeps the page
  (`kept?`), and its toast's Undo puts the role back with `Scope.create(ProjectMember, :add, ...)`.
  Three queries; Undo costs what `:add` costs.
- **F10, runs.** A run of an archived workflow shows an "Archived" chip in its row
  (`run-archived`), read from the workflow the row already loads; no query. It shows on the next
  read: archiving broadcasts nothing the Runs table follows.

## Open

- The Chrome check on :4030 (master and site admin) once this branch runs there. The host compiles
  `__extensions` working trees, not this worktree.

## Gotchas

- The suite uses gervaz's own Gettext backend, so MF2 warnings of the CMS do not show in tests;
  a test that needs them puts `MishkaCmsCore.Gettext` as `:mishka_gervaz, :gettext_backend`
  (FRICTION.md, 2026-12-19).
- `put_values/2` with `q: nil` runs the form's `on_validate`, which sends `{:library_q, ""}`; the
  page treats it as no change since the address already dropped `q`.
