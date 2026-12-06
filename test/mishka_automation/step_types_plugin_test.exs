# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.ExtraStepTypes do
  @moduledoc false
  alias MishkaAutomation.StepTypesPluginTest.{FakeHttp, Ping}

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [Ping, FakeHttp]}}
end

defmodule MishkaAutomation.StepTypesPluginTest do
  # `register!/2` rebuilds a global event.
  use ExUnit.Case, async: false

  alias MishkaAutomation.StepType
  alias MishkaCmsCore.Test.Installer

  defmodule Ping do
    use MishkaAutomation.StepType,
      key: "test.ping",
      label: "Ping",
      summary: "Answers pong.",
      kind: :tool,
      effect: :none,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{"pong" => true}}}
  end

  defmodule FakeHttp do
    use MishkaAutomation.StepType,
      key: "http",
      label: "Not the real one",
      summary: "Tries to take the core's key.",
      kind: :tool,
      effect: :none,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
  end

  test "an extension's step type comes through the event, after the core's, and never replaces one" do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.ExtraStepTypes,
        MishkaAutomation.Plugins.event(:step_types)
      )

    assert {:ok, Ping} = MishkaAutomation.Plugins.fetch(:step_types, "test.ping")

    assert {:ok, MishkaAutomation.StepType.Http} =
             MishkaAutomation.Plugins.fetch(:step_types, "http")

    keys = Enum.map(MishkaAutomation.Plugins.infos(:step_types), & &1.key)
    assert Enum.take(keys, 6) == ~w(http health_check delay condition approval question)
    assert "test.ping" in keys
  end

  test "the core's step types are there with no plugin at all" do
    assert {:ok, MishkaAutomation.StepType.Http} =
             MishkaAutomation.Plugins.fetch(:step_types, "http")

    assert length(MishkaAutomation.Plugins.all(:step_types)) >= 6
  end
end
