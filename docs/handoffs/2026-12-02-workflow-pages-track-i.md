# 2026-12-02: workflow pages, Track I (Connections, #31)

Branch `feat/wf-i-connections`, merged into `feat/stage-0-ground-work`. Read the Track 0, X and H
handoffs first; this file lists only what Track I added. It is the owner's "small version":
a connection saved once per site, picked by name, its secret never written anywhere.

## What exists now

| Piece | Where | Note |
|---|---|---|
| Connection | `MishkaAutomation.Connection` (table `mishka_automation_connections`) | `name` (`:ci_string`, unique in the site whatever its case), `description`, `kind`, `options` (the kind's own answers), `base_url`, `sealed_secret` (sensitive, never public), `ends_at`, `paused_at`, `last_used_at`, `refused_at`; calculation `health` (`:ok :ends_soon :refused :ended :paused`); code interfaces `create_connection`, `get_connection`, `list_connections`, `update_connection`, `destroy_connection` |
| Checks on save | `Resources.Changes.ConnectionSetup` | kind registered, options built by the kind's guarded_struct, an http(s) `base_url` for a kind that is sent, a secret of 8 characters or more (needed on create, kept when empty on update), `ends_in` (`never 30 90 365`, `keep` on update), `paused` |
| Sealing | `MishkaAutomation.Connections` | `seal/1` uses `Phoenix.Token.encrypt/4` with the endpoint, as `MishkaCmsCore.Settings` seals a `:secret` setting (the core has no cloak or AshCloak). `sign/3` opens it only while a step runs; `used/2` writes the last use and a 401/403 refusal; `choices/2` feeds the builder |
| Kinds are plugins | `MishkaAutomation.ConnectionKind`, `ConnectionKinds.{ApiKey, Bearer, Basic, WebhookSecret}`, `Plugins` kind `:connection_kinds` on `"automation:connection_kinds"` | `key label summary settings sends? headers/2`; contract in `Test.PluginCase` (`check!(:connection_kinds, …)`) |
| HTTP step | `StepTypes.Http` | `connection` setting; with one, `url` may be a path under `base_url`; the request goes only to the connection's scheme, host and port; a header whose name reads like a secret is refused in the settings ("Save it as a connection…"); `preview/2` names the connection and opens nothing |
| Builder picker | `StepType.setup_keys/1` (was `/0`, now given `%{site_id, actor}`), `Http.setup_keys/1`, `Builder.Typed.setup_keys/1`, `StepRail` puts `site_id` in the Setup form's defaults | Connection is a select of the site's connections that are sent, with "No connection" |
| Settings part | `MishkaAutomationWeb.Settings.Connections` (order 20, icon `key`, count), `Settings.ConnectionCells`, gervaz table and form in `Resources.Fragments.ConnectionAdmin` | search, All / Needs a look / Paused with counts, row Open → edit window, New connection, Remove (asks), "Choose one site" on All sites |
| Page protocol | `Settings.Index` attaches `Windows` (`outside: ["site-limits"]`) and answers `{:settings_window, :open \| :close, id}` | `docs/agents/admin-pages.md`, "A part of the Settings page" |
| Telemetry | `[:mishka_cms, :automation_connection, :opened]`, `[:mishka_cms, :automation_connection, :refused]` (`:why`) | metadata names the connection, never the secret |
| Real time | `automation:connection[:<site>]:created\|updated\|destroyed` | the table follows a save, a pause and a use |

## Proven by tests

- `engine/connection_secrets_test.exs`: the secret reaches the request, and appears in no draft,
  version, run (`input`, `data`, `definition`, `error`), step run, journal, step log, CSV or JSON
  export, or telemetry; a sandbox run records `connection` by name and emits no `:opened`; another
  host is refused before any request; a paused connection is refused; a 401 shows as `:refused`.
- `connection_test.exs`, `http_connection_test.exs`, `settings_connections_test.exs`,
  `plugin_contracts_test.exs` (the four core kinds), `settings_page_test.exs` (Connections is first).
- `MIX_TEST_PARTITION=_wfi mix ci` green (490 tests).

## Chrome (port 4025, `mishka_cms_automation_wfi`)

Master on `127.0.0.1:4025`, site admin `admin@localhost.test` on `localhost:4025`. The host's
session cookie was renamed locally (`_mishka_cms_wfi_key`, uncommitted) so other tracks' sign-ins
on the same hosts were not touched. Walked: All sites ("Choose one site"), New connection (bad
address and short secret refused under their fields, then saved: toast, row, Healthy), Open
(secret empty, "As it is now"), Paused (row turns Paused live, Paused count 1), Cancel with a change
("Discard your changes?", Keep editing), the builder's Connection picker, Run now while paused
(fails: "is paused"), a real run (example.com answered, last used set), a sandbox run (recorded,
`"connection": "Warehouse API"`). A full dump of the host database and the server log hold the test
secret zero times. Console and server log clean. Screenshots `scratchpad/screens/wfi-*.jpg`.

## Not done, or open

- [ ] One connection's own page (#72): Open uses the edit window instead.
- [ ] Not built from #31's form: OAuth app, "Test it after saving", projects that may use it,
      "Runs that start by themselves", bots, calls a minute, "Used by" (workflows naming it), the
      7-day warning to the owner.
- [ ] Templates' "Connect {name}" (Track F): a template carries the connection's name only.
- [ ] `# core:` a public seal/open in `MishkaCmsCore.Settings` (today private) would let this module
      call the core instead of repeating `Phoenix.Token.encrypt` with its own salt.
- [ ] The Connections count in the side menu is one `count` query per render of the page.
- [ ] The gervaz table's empty state draws no icon (`"search"` is not a design icon there).
