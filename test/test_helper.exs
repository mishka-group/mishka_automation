# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# A run killed between a test stopping one of this extension's plugins and its `on_exit` leaves the
# plugin stopped in the installer's Mnesia, where it stays across runs; the boot below would wait
# for it to join its event for ever. Every plugin of this extension is switched back on first.
for plugin <- MishkaAutomation.Application.plugins(),
    %{status: :stopped} <- [MishkaInstaller.Event.Event.get(:name, plugin)] do
  {:ok, _enabled} = MishkaInstaller.Event.Event.enable(plugin, false)
end

# A tap (`MishkaAutomation.Triggers.Taps`) is a module made at run time, so the record a run left in
# the installer's Mnesia names a module this run has not made; until it is dropped, its event
# answers without running any plugin. Every plugin whose module is gone is dropped first.
MishkaInstaller.Event.Event.unregister_gone(false)

# The installer leaves its children out when it is built for :test, and the core's boot supervises
# them all but Discovery (`MishkaCmsCore.Application.installer_children/0`), which reads the events
# the code fires for the CMS event trigger (`MishkaAutomation.Triggers.Events`). It runs here as it
# runs in a host.
if is_nil(Process.whereis(MishkaInstaller.Event.Discovery)) do
  {:ok, _discovery} =
    Supervisor.start_child(MishkaInstaller.Supervisor, MishkaInstaller.Event.Discovery)
end

# The CMS's test boot, as every extension's suite runs it: the repo and its sandbox, the endpoint,
# the core's plugins and this extension's (`MishkaAutomation.Application.plugins/0`), awaited by
# message, and the test plugins a killed run left behind swept first.
:ok =
  MishkaCmsCore.Test.Boot.start!(
    otp_app: :mishka_automation,
    repo: MishkaAutomation.Repo,
    endpoint: MishkaAutomation.TestEndpoint,
    plugins: MishkaCmsCore.Application.plugins() ++ MishkaAutomation.Application.plugins(),
    sweep: ["Elixir.MishkaAutomation.Test.Hooks.", "Elixir.OutsideNotes."]
  )

# The permission names this extension declares (`MishkaAutomation.Provision.permissions/0`), stored
# as setting it up on a site stores them: committed and outside every test's sandbox, as
# `Boot.start!/1` stores the core's. A name is unique in the whole table, so a test that wrote one
# itself held up every other test that granted it. A name nobody declared is stored by no one here,
# and `MishkaAutomation.PermissionNamesTest` finds it.
{:ok, _catalogue} =
  MishkaCmsCore.Install.Bootstrap.ensure_permissions(MishkaAutomation.Provision.permissions())

# The test embedder (`MishkaAutomation.Test.KnowledgeStubEmbedder`) is installed for the whole
# suite, as a host installs a plugin, so the tests that embed stay async.
{:ok, _embedder} =
  Supervisor.start_child(
    MishkaInstaller.Supervisor,
    MishkaAutomation.Test.KnowledgeStubEmbedder.Hook
  )

:ok = MishkaCmsCore.Test.Installer.await([MishkaAutomation.Test.KnowledgeStubEmbedder.Hook])

# The test reranker (`MishkaAutomation.Test.KnowledgeStubReranker`) is installed the same way; a site
# uses it only once it picked it (`MishkaAutomation.Test.Knowledge.stub_reranker/2`).
{:ok, _reranker} =
  Supervisor.start_child(
    MishkaInstaller.Supervisor,
    MishkaAutomation.Test.KnowledgeStubReranker.Hook
  )

:ok = MishkaCmsCore.Test.Installer.await([MishkaAutomation.Test.KnowledgeStubReranker.Hook])

# The reference memory system (`MishkaAutomation.Test.KnowledgeReferenceSystem`) keeps its pieces
# in a table this process owns, so it outlives every test.
:ok = MishkaAutomation.Test.KnowledgeReferenceSystem.start()

# The scale benchmark runs only when asked (`--include scale`); the query benchmarks (`:bench`,
# test/mishka_automation/engine/step_cost_test.exs) run on CI, and locally when asked
# (`--include bench`).
bench = if System.get_env("CI"), do: [], else: [:bench]
ExUnit.start(assert_receive_timeout: 2_000, exclude: [:scale | bench])
Ecto.Adapters.SQL.Sandbox.mode(MishkaAutomation.Repo, :manual)

# The media files the suite's sites kept (`config/test.exs`).
ExUnit.after_suite(fn _result -> File.rm_rf!(MishkaCmsCore.Runtime.Media.static_dir()) end)

# The engine tests' step type (`MishkaAutomation.Test.Work`) counts its calls in a table this
# process owns, so it outlives every test.
MishkaAutomation.Test.Work.reset()
