# 2026-12-23: small open issues (#74, #37, #64, #11)

## Done

- **#74, a reason for a stop.** `Settings.Installed.set/5` refuses to turn off a plugin that
  workflows use without a reason (`{:error, :reason}`); `Settings.Why` keeps who, when and why, and
  Settings, the plugin's page and an agent's switch all ask through it.
- **#37, the price list.** `Spend.Prices` reads the public list `llm_db` is made from once a day
  (`PriceList`, an AshOban trigger) and lays what changed over the built-in prices. A price typed on
  a model stays first. A failed refresh keeps the last prices and Trust and budgets says since when.
- **#64, the same call twice.** An outside agent names a call with a key: `key` on the `call_tool`
  door, `_meta["mishka.tools/key"]` on a full tool list, the third argument of `hub.call` in Lua.
  `HubClaim` holds a call that waits for a person too (`:asked`). See `docs/mcp-hub.md`, "A call sent
  again", and ADR 0044.
- **#11, the server stops in a step.** `Engine.Step` writes a step that must not repeat on its row
  (`StepRun` `:called`) just before the call, so the run that goes on does not call it again. A
  for-each with such a step in its body takes a branch per item. See
  `docs/when-a-step-runs-twice.md`.

## Tests

- `engine/server_stop_test.exs` kills the process trees of the queues and the engine at every step of
  a run. It and `engine/stop_race_test.exs` share `Test.RealQueues`: not sandboxed, so no other
  suite may use the same database. Run them with `--repeat-until-failure` after a change of the walker.
- `spend/prices_test.exs`, `hub_call_key_test.exs`, `plugin_page_test.exs`.
- `builder/settings_kept_test.exs` is one test for each step type and each template, so a failure
  names both.

## The host

New: `called_piece` on the step runs, `call_id` and an index on the hub's claims. Codegen, migrate and
restart. The price list has no table; its job starts with the restart.

## Open

- #37: what a bot spends (#58), and the level that drops after failed checks (#336, #41).
