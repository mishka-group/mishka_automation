# Hub rules: two red tests (2026-12-13)

Local `master`, not pushed. Tests ran in `../_wt_auto_small` detached at master,
`MIX_TEST_PARTITION=_fix3`; it is back on `lane/auto-small`.

## Done

- `test(hub)`: `cross_site_test` "every write that names another row is tried here" failed on
  `ToolChange :rule`. Not a leak: `rule_id` names a rule in the tenant's own setting
  (`Hub.Rules.Kept.removed/2`). Each world now seeds one rule (`runs.start`, `:ask`) and
  `references/0` tries removing site A's rule from site B (refused), `control: false`.
- `fix(hub)`: `Hub.Rules` tie-break key covered only cap, source rank, line and tool, so rules
  differing in scope, risks or id tied and the verdict depended on order. The key now ends with
  every field. Regression test in `hub/rules_test.exs`.

## Gotchas

- A `ToolChange :rule` write inside a test's own transaction times out: its after-commit
  `SettingsState.refresh_key/2` waits on the connection the test holds (FRICTION row).
- `cp` is interactive in this shell; use `/bin/cp -f`.

## Open

Nothing from this task.
