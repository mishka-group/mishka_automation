# Handoff: one tool's schema can no longer hang the hub (2026-12-15)

Branch `fix/hub-schema-bound`, from master `15d0ef1d`, PR #211 (none was open after #210
merged), paired with mishka-group/mishka_file_seller#93.

## What was wrong

The hub page's `assign_async(:hub)` runs `Hub.Page.Facts.read/3`, which prices each group with
`Hub.Protocol.Full.definitions/1`, so it built the Ash AI input schema of every tool on every
load. Ash AI 1.5.6 never returns from the filter schema of a read whose resource has a public
`first` aggregate of another aggregate (File seller's `Product.file_count`, public until
mishka_file_seller's fix of the same day). Every block drawn from `@hub` stayed a skeleton, and
the full `tools/list`, `describe_tool`, the Library page and every call of those tools hung the
same way, one scheduler at 100%.

## Done

- **`Hub.Tool.ash_schemas/1`** builds the Ash AI part of many tools' schemas, each in its own
  task under `Hub.Tool.tasks/0` (a new `Task.Supervisor` in `Application`), as many at once as
  there are schedulers, each killed after `config :mishka_automation, :hub_schema_timeout`
  (2000 ms by default). `Task.Supervisor.async_stream_nolink/4` with `on_timeout: :kill_task`:
  no `rescue`, and a crash is an `{:exit, reason}` too.
- **`Hub.Catalog`** builds them once with its tools, for the action anyone runs and for a
  master's twin, and keeps them in the same `:persistent_term` beside the tools
  (`{stamp, offered, schemas}`). A tool one of whose schemas does not build is dropped with one
  warning and `dropped_event/0` (`reason: :schema`). `Catalog.ash_schema/1` reads one back.
- **`Hub.Tool.schema/1`** reads the kept part by `Tool.schema_key/1` (`{resource, action,
  get_by}`) and builds only for a tool the catalogue does not hold. The page, `tools/list`,
  `describe_tool`, Lua docs and every call build nothing now.
- Measured on :4030 (950 tools, 1446 distinct schemas, 10 schedulers): a catalogue build went
  from about 0.2 s to about 0.87 s, once per plugin change; the definitions of every tool, which
  each page load built in about 1.5 s, are read in about 25 ms.
- Test support `test/support/hub_stuck.ex`: an enum type whose `values/0` never returns, so Ash
  AI's schema of a read of `Test.HubStuck.Note` never builds, and its `"hub:tools"` plugin.

## Checks

Format, `compile --warnings-as-errors` (dev and test), credo `--strict` on the touched files.
Tests in a scratch copy (own partition, `mix ash.codegen ci`): `test/mishka_automation/hub` and
every `test/mishka_automation_web/hub_*_test.exs`, 841 passing in 140 s. The two new tests fail on
master's code (the page test times out at 60 s) and pass here. The full suite and the heavy
checks are left to GitHub CI (owner's rule); master's ten known red tests are untouched.

## Live on :4030 (master, site local-store)

The hub page fills: 787 tools from 6 sources, 7 of 7 servers answer, six built-in MCP cards with
their costs, three made MCPs, What an agent may do, the call log. The Library page of
`file_seller:product:read` opens. No `[error]` or `[warning]` in the server log, no console
error, and the beam sits at about 2% CPU after the load.

## Next

- `TODO.md` MCP hub: a dropped tool shows only in the log; the page could say so. Issue to file.
- An upstream Ash AI fix is prepared (not pushed); when it ships, the bound stays as the guard.
