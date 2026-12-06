# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.ExtraStepTypes do
  @moduledoc false
  alias MishkaAutomation.StepTypesPluginTest.{FakeHttp, Ping}

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [Ping, FakeHttp]}}
end

defmodule MishkaAutomation.StepTypesPluginTest do
  # `register!/2` rebuilds a global event.
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.Case, only: [plug_in: 2]

  alias MishkaAutomation.StepType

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
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.ExtraStepTypes)

    assert {:ok, Ping} = MishkaAutomation.plugin(:step_types, "test.ping")

    assert {:ok, StepType.Http} = MishkaAutomation.plugin(:step_types, "http")

    keys = Enum.map(MishkaAutomation.plugin_infos(:step_types), & &1.key)
    assert Enum.take(keys, 6) == ~w(http health_check delay condition approval question)
    assert "test.ping" in keys
  end

  test "the core's step types are there with no plugin at all" do
    assert {:ok, StepType.Http} = MishkaAutomation.plugin(:step_types, "http")

    assert length(MishkaAutomation.plugins(:step_types)) >= 6
  end
end
