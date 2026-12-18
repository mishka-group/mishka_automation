# Handoff: the site's settings tools, guarded inputs, hub coverage and the security review (2026-12-18)

Local branch `gap/y` from `fix/hub-key-window` (PR #212). The coordinator cherry-picks it. It
covers the code parts of #203, #205 and #193. The local `mix.lock` (sibling paths) stays out of
the commits.

## Done

- **#203, the settings forms.** The forms with no table (`JobsForm`, `LimitsForm`, `StandInForm`,
  `Decisions.RulesForm`, `Triggers.DefaultsForm`), the computed lists (`MemoryWorkflow`,
  `MemoryFailure`, `StepTypeField`, `StepTypeHook`, `StepTypeWorkflow`) and the hub's rules tables
  (`HubSiteRule`, `HubRowRule`) carry a tenant (`strategy :context, global? true` on
  `Ash.DataLayer.Simple`). Their tools are now the site's (`open_to: :staff`). A save takes its
  site from `Helpers.FormSite.of/2`: the person's own site, or the named one for a master.
  Anything else is Forbidden. `MemoryNode` stays a master's. Tests: `agent_actions_test.exs`
  "settings", `__helpers/form_site_test.exs`.
- **#203, guarded inputs.** `Trigger`, `Connection`, `SavedTemplate`, `Alert`, `BlockRule`,
  `HubMcp` and `HubClient` use `GuardedStruct.AshResource` (`auto_wire true`). The `rules` lists
  stay out, because `dynamic_field` takes only a map. `Hub.Limits` now reads a guarded enum's
  text, so `describe_tool` shows it. Test: `hub/guarded_inputs_test.exs`.
- **#205, coverage.** `Hub.Coverage.by_app/0` and `coverage_test.exs`: 1,283 actions, 733
  reached by a hub tool, 550 skipped with a reason, 0 undeclared (mishka_automation 652/275/377,
  mishka_cms_builder 58/41/17, mishka_cms_core 573/417/156).
- **#205, security review.** `docs/hub-security-review.md` and `security_review_test.exs`.
  `HubRule`'s system actions are now skipped with a reason instead of derived.
- **#193, DSL lines.** `agent_rules` lines are written as `gettext_noop("...")`. A test reads
  every block under `lib`, and the extractor was checked to find them.

## Open

- #193 TODO.md "An MCP's and a key's rules are still a list on their row": a move to the
  `HubRule` table. The door, `Hub.Auth`, `HubMadeGroups`, `HubOpenIndex` and `HubRowRules`
  would read the table, so it needs a migration and touches `hub/call.ex`.
- #193 stage 6: the design board and its picture on the issue, then the Chrome check.
- #205 part 3, the Chrome pass, and the owner's test guide with `http://localhost:4030` links.
- The builder's `snippet:for_editor` and `page_comment:for_editor` compare `section == nil`
  (finding 3 of the review).

## Gotchas

- `FRICTION.md` 2026-12-18 rows: `dynamic_field` rejects lists, a guarded enum is text, the
  bypassing site reads, and DSL lines that need `gettext_noop`.
- The hub limits calls a minute per caller and per site. A test that calls hundreds of tools
  raises both (`security_review_test.exs`).
