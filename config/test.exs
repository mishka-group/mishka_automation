# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

import Config

# The extension owns its own database when it is tested on its own, so it can be developed and
# released from its own repository without the CMS around it. Nothing in here reaches a dev, prod or
# published build: `config/` is outside the hex `files:` list and this file only loads under :test.
config :mishka_automation, MishkaAutomation.Repo,
  username: System.get_env("POSTGRES_USER", "postgres"),
  password: System.get_env("POSTGRES_PASSWORD", "postgres"),
  hostname: System.get_env("POSTGRES_HOST", "localhost"),
  # a cluster of its own for the `:scale` test (docs/knowledge.md, "Scale")
  port: "POSTGRES_PORT" |> System.get_env("5432") |> String.to_integer(),
  database: "mishka_automation_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  # A run that records real answers waits for a real provider (`mix mishka_automation.ai.record`).
  ownership_timeout: if(System.get_env("MISHKA_AI_RECORD") == "1", do: :infinity, else: 120_000),
  # A test that commits its rows (`Sandbox.mode(Repo, :auto)`) gives each process that queries a
  # connection of its own until the process ends: engine/queue_isolation_test.exs holds 10 before
  # its last jobs start, so the pool has at least 20, also on a machine with few cores. The scale
  # benchmark sets more: it runs twenty engine jobs at once, each with Jido's writes.
  pool_size:
    "AUTOMATION_POOL"
    |> System.get_env("#{max(System.schedulers_online() * 2, 20)}")
    |> String.to_integer(),
  # Postgres compiles (JIT) a query it takes for a costly one. The suite's rolled back rows leave the
  # tables large and uncounted until autovacuum comes, so for the first minute it spends up to 5 s
  # compiling a query over all sites that runs in 1 ms.
  parameters: [jit: "off"],
  # a test whose processes share the sandbox's one connection (two trigger events at once) waits
  # for the other's whole transaction, longer than the default 50 ms under a busy machine
  queue_target: 5_000,
  # Knowledge's vectors are pgvector's `vector` type (`MishkaAutomation.Test.PostgrexTypes`).
  types: MishkaAutomation.Test.PostgrexTypes

config :mishka_automation, ecto_repos: [MishkaAutomation.Repo]

# The document's own resources reach into accounts and runtime — a post belongs to a site and is written
# by a user — so the schema this extension tests against has to include those domains, not just its
# own. Listing them here is what makes `mix ash.codegen` emit their tables into this extension's
# migrations. The builder's are listed because its editor history is a branch of the core's activity
# log, which reads every installed source's table in one query.
config :mishka_automation,
  ash_domains: [
    MishkaAutomation,
    MishkaCmsCore.Runtime,
    MishkaCmsCore.Accounts,
    MishkaCmsCore.Notify,
    MishkaCmsCore.Mail,
    MishkaCmsBuilder
  ]

config :mishka_automation, MishkaAutomation.TestEndpoint,
  http: [ip: {127, 0, 0, 1}, port: 4113],
  secret_key_base: String.duplicate("mishka-automation-standalone-test-secret", 2),
  pubsub_server: MishkaCmsCore.PubSub,
  server: false,
  # Without this Phoenix answers "no \"500\" html template defined" and hides the real exception.
  render_errors: [formats: [json: MishkaAutomation.TestErrorJSON], layout: false],
  live_view: [signing_salt: "mishka-automation-test-salt"]

# The media library writes a site's files into a folder of the suite's own, which goes when the
# suite ends (`test/test_helper.exs`), never into this repository's `priv/static/uploads`.
config :mishka_cms_core,
  media_static_dir:
    Path.join(System.tmp_dir!(), "mishka_automation_test#{System.get_env("MIX_TEST_PARTITION")}")

# Every test calls the OAuth server from 127.0.0.1 on one cached site, more often in a minute than an
# agent does; the test of the limit sets it low for itself.
config :mishka_automation, MishkaAutomation.Hub.OAuth.Request,
  authorize_a_minute: 10_000,
  token_a_minute: 10_000

# A fixed JWT key is fine: it signs tokens that live and die inside one test run.
config :mishka_cms_core,
  token_signing_secret: String.duplicate("mishka-automation-test-jwt-secret", 2)

# `ApiTenantLookupPlug` resolves the tenant from the Host header in a real request and from
# `conn.host` under this flag, because a test builds its conn rather than receiving one over a socket.
# Without it every request is answered 400 `missing_host`.
config :mishka_cms_core, env_test?: true

config :ash, policies: [show_policy_breakdowns?: true], disable_async?: true

# A message the locale has no translation for reads as its text behind a `"[<locale>] "` marker, so a
# test sees a word go through `MishkaCmsCore.Gettext` in the reader's locale without a `.po` for it.
config :mishka_cms_core, :gettext_marks_untranslated, true

# Jobs are asserted on, not run, so nothing drains a queue behind a test's back; only the scale
# benchmark (`AUTOMATION_SCALE=1`, test/mishka_automation/engine/scale_test.exs) runs the
# engine's queues for real.
case System.get_env("AUTOMATION_SCALE") do
  nil ->
    config :mishka_automation, Oban,
      repo: MishkaAutomation.Repo,
      testing: :manual,
      queues: false,
      plugins: false

  _scale ->
    config :mishka_automation, Oban,
      repo: MishkaAutomation.Repo,
      testing: :disabled,
      queues: [automation: 10, automation_runs: 10, automation_branches: 10],
      plugins: false,
      stage_interval: 100
end

# A level is earned from a few runs in tests, so the samples and the trust tests stay fast.
config :mishka_automation, MishkaAutomation.Workflow.Trust,
  runs: 4,
  in_a_row: 3,
  spread_days: 1

# The Trust page counts its head again at once in tests, never waiting the 2 s it waits in use.
config :mishka_automation, MishkaAutomationWeb.Live.Admin.Dashboard.Trust.Index, head_every: 0

# A page reads its counts again at once in tests, never waiting the second it waits in use.
config :mishka_automation, MishkaAutomationWeb.Live, every: 0

# The counted depth stops (`MishkaAutomation.Triggers.DeepStops`) and the calls turned away
# (`MishkaAutomation.Triggers.TurnedAway`) are written when a test calls
# `flush/0`: its own timer would write after the counting test's sandbox connection is gone.
config :mishka_automation, MishkaAutomation.Triggers.DeepStops, every: to_timeout(day: 1)
config :mishka_automation, MishkaAutomation.Triggers.TurnedAway, every: to_timeout(day: 1)

# Boot-time settings seeding announces itself over PubSub; tests neither need nor assert it.
config :mishka_cms_core, seed_announce: false

# EVERY TEST SIGNS IN FROM 127.0.0.1, so the limits the CMS ships with would throttle the suite long
# before they throttled anybody guessing a password.
config :mishka_cms_core, MishkaCmsCore.Accounts.AuthRateLimit, limit: 1_000_000

# Hashing is the single slowest thing in a suite that creates a user per test.
config :bcrypt_elixir, log_rounds: 1

config :logger, level: :warning
config :phoenix, :plug_init_mode, :runtime

# The core's runtime asset compilers read these even when a test never invokes the binaries; without
# them the suite logs "esbuild/tailwind version is not configured". The profile names follow
# `:"#{host_app}_js"` / `:"#{host_app}_css"`, as `mishka_blog` and `mishka_document` name theirs.
config :esbuild,
  version: "0.28.2",
  mishka_automation_js: [
    args: [],
    env: %{
      "NODE_PATH" =>
        Path.join(Path.expand("..", __DIR__), "priv/static/temp/js_assets/node_modules")
    }
  ]

config :tailwind,
  version: "4.3.5",
  mishka_automation_css: [
    args: ~w(),
    cd: Path.expand("..", __DIR__)
  ]

# Swoosh boots an HTTP client for real delivery and refuses to start without one. Tests neither send
# nor need it — the test adapter captures what would have been sent.
config :swoosh, api_client: false

config :mishka_cms_core, MishkaCmsCore.Mailer, adapter: Swoosh.Adapters.Test

# Email goes to the test adapter unless a test picks another provider — see `MishkaCmsCore.Mail`.
config :mishka_cms_core, mail_dev_mailbox: true, mail_default_provider: "dev_mailbox"

# mishka_installer decides whether to start its own supervision tree (Mnesia registry, event and
# compile handlers) from `MishkaInstaller.__information__().env`, so that ITS suite runs without
# them — but a dependency is built in the host's env, so a test run inherits that and every
# `Hook.call` returns its input untouched: no dashboard widgets, no settings:register, no filter
# seams. `:project_env` is the library's own override, and it is kept because it works whenever it
# is consulted.
#
# IT IS NOT ENOUGH ON ITS OWN. `__information__/0` reads `System.get_env("MIX_ENV")` BEFORE this
# key, and the choice is a compile-time branch in the dependency — so an exported `MIX_ENV` at the
# moment `deps/` was built silently wins, and a routine `mix deps.get` is all it takes.
# `MishkaCmsCore.Application` therefore supervises whatever the library left out, ahead of the first
# plugin and in every environment; see `MishkaCmsCore.Application.installer_children/0`.
config :mishka_installer, project_env: :dev

config :mishka_installer, MishkaInstaller.MnesiaRepo,
  mnesia_dir: Path.expand(".mnesia/test"),
  essential: [MishkaInstaller.Event.Event, MishkaInstaller.Installer.Installer]

# Whose admin routes `extension_routes(:admin)` mounts — on its own, this extension's.
config :mishka_cms_core, extensions: [MishkaAutomationWeb]

# Step types reach other servers through Req (`MishkaAutomation.StepType.Net`); in the suite every
# request goes to a `Req.Test` stub instead of the network.
config :mishka_automation, req_options: [plug: {Req.Test, MishkaAutomation.StepType.Net}]

# The Control room reads its map at most once every two seconds while changes come; a test reads
# each change at once, and the throttle's own test sets it back.
config :mishka_automation, :control_refresh_every, 0

# Memory runs' samples and minute counts are written by the tests themselves, and no plan is
# warmed as the app starts (`MishkaAutomation.Memory.Keeper`): its tasks may not reach the sandbox.
config :mishka_automation, MishkaAutomation.Memory.Keeper, flush: false, warm: false

# Outside servers of the MCP hub (#183): the tests start a real server on this machine
# (`MishkaAutomation.Test.OutsideServer`) and reach it as `localhost`; every other address inside
# the network stays refused, as in production.
config :mishka_automation, MishkaAutomation.Hub.Servers, private_hosts: ["localhost"]

# A connection's secret goes over plain http only to the servers the suite starts on this machine.
config :mishka_automation, MishkaAutomation.Connection.Address, private_hosts: ["localhost"]

# The model call's stand-in provider runs on this machine; Cohere's address is only named by the
# reranker's test, whose calls go to a stub, so its name is not looked up.
config :mishka_automation, MishkaAutomation.AI.Auth, private_hosts: ["localhost", "api.cohere.ai"]

# The one listing call that checks a typed key before it is sealed goes to a `Req.Test` stub of
# that name (`MishkaAutomation.Test.AI.key_check/1`), never to a provider.
config :mishka_automation, MishkaAutomation.AI.Hooks.KeyCheck,
  req_options: [plug: {Req.Test, MishkaAutomation.AI.Hooks.KeyCheck}]

# An answered Decisions card shows its answer, then the page opens the next one when the page's own
# `{:settle, id}` comes. A test sends that message itself, so no clock decides when.
# The same goes for the moment a card that came by itself is guarded (`{:card_guard_over, id}`).
config :mishka_automation, decision_settle_ms: 600_000, decision_guard_ms: 600_000

# The `req_llm` embedder (`MishkaAutomation.Knowledge.Embedder.ReqLlm`) calls the provider through
# ReqLLM; in the suite every call goes to a `Req.Test` stub of that name instead of the network.
config :mishka_automation, MishkaAutomation.Knowledge.Embedder.ReqLlm,
  req_http_options: [plug: {Req.Test, MishkaAutomation.Knowledge.Embedder.ReqLlm}]

# A failed model call is tried again after a wait that starts here instead of at one second.
config :mishka_automation, MishkaAutomation.AI.Call, try_wait: 1

# The `req_llm` reranker (`MishkaAutomation.Knowledge.Reranker.ReqLlm`) the same way.
config :mishka_automation, MishkaAutomation.Knowledge.Reranker.ReqLlm,
  req_http_options: [plug: {Req.Test, MishkaAutomation.Knowledge.Reranker.ReqLlm}]

# A step's request (`MishkaAutomation.StepType.Net`) looks its host up through the suite's own
# resolver too, so a test passes the same whatever the network's DNS answers.
config :mishka_automation, :resolver, &MishkaAutomation.Test.Helpers.Http.resolve/2

# A captured link (`MishkaAutomation.Knowledge.Source.Link`) is fetched through core's SafeFetch;
# in the suite it goes to a `Req.Test` stub of that name, and names resolve through the suite's
# own resolver (`MishkaAutomation.Test.Knowledge.resolve/1`): a host starting `inside.` answers a
# private address, every other a public one, so no test reaches the network or DNS.
config :mishka_automation, MishkaAutomation.Knowledge.Source.Link,
  fetch: [
    req_options: [plug: {Req.Test, MishkaAutomation.Knowledge.Source.Link}, retry: false],
    resolver: &MishkaAutomation.Test.Knowledge.resolve/1
  ]

# A crawl (`MishkaAutomation.Knowledge.Source.Crawl`) waits a second between two pages of a
# host; the suite asserts what it read, not the pacing, so it waits none.
config :mishka_automation, MishkaAutomation.Knowledge.Source.Crawl, delay: 0

# The core parser `pdf` (`MishkaAutomation.Knowledge.Parser.Pdf`) reads through a stand-in
# script in the suite, so a test runs where Poppler is not installed.
config :mishka_automation, MishkaAutomation.Knowledge.Parser.Pdf,
  command: Path.expand("../test/support/fixtures/knowledge/pdftotext", __DIR__)

# The stand-in of the sample eval suites (`MishkaAutomation.Dev.EvalStandIn`) takes two seconds a
# case on a development site, so a person sees its run go on; in the suite it takes none.
config :mishka_automation, eval_stand_in: [seconds: 0]
