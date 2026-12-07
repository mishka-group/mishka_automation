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

# The CMS's test boot, as every extension's suite runs it: the repo and its sandbox, the endpoint,
# the core's plugins and this extension's (`MishkaAutomation.Application.plugins/0`), awaited by
# message, and the test plugins a killed run left behind swept first.
:ok =
  MishkaCmsCore.Test.Boot.start!(
    otp_app: :mishka_automation,
    repo: MishkaAutomation.Repo,
    endpoint: MishkaAutomation.TestEndpoint,
    plugins: MishkaCmsCore.Application.plugins() ++ MishkaAutomation.Application.plugins(),
    sweep: ["Elixir.MishkaAutomation.Test.Hooks."]
  )

# The scale benchmark runs only when asked (`--include scale`).
ExUnit.start(assert_receive_timeout: 2_000, exclude: [:scale])
Ecto.Adapters.SQL.Sandbox.mode(MishkaAutomation.Repo, :manual)

# The engine tests' step type (`MishkaAutomation.Test.Work`) counts its calls in a table this
# process owns, so it outlives every test.
MishkaAutomation.Test.Work.reset()
