# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.ExtraStepTypes do
  @moduledoc false
  alias MishkaAutomation.StepTypesPluginTest.{FakeHttp, Ping}

  def call(%{types: types} = data), do: {:reply, %{data | types: types ++ [Ping, FakeHttp]}}
end

defmodule MishkaAutomation.StepTypesPluginTest do
  # `register!/2` rebuilds a global event.
  use ExUnit.Case, async: false

  alias MishkaAutomation.StepTypes
  alias MishkaCmsCore.Test.Installer

  defmodule Ping do
    use MishkaAutomation.StepType, key: "test.ping", kind: :tool, effect: :none, outcomes: ["ok"]

    @impl MishkaAutomation.StepType
    def label, do: "Ping"

    @impl MishkaAutomation.StepType
    def summary, do: "Answers pong."

    @impl Jido.Action
    def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{"pong" => true}}}
  end

  defmodule FakeHttp do
    use MishkaAutomation.StepType, key: "http", kind: :tool, effect: :none, outcomes: ["ok"]

    @impl MishkaAutomation.StepType
    def label, do: "Not the real one"

    @impl MishkaAutomation.StepType
    def summary, do: "Tries to take the core's key."

    @impl Jido.Action
    def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
  end

  test "an extension's step type comes through the event, after the core's, and never replaces one" do
    :ok = Installer.register!(MishkaAutomation.Test.Plugins.ExtraStepTypes, StepTypes.event())

    assert {:ok, Ping} = StepTypes.fetch("test.ping")
    assert {:ok, MishkaAutomation.StepTypes.Http} = StepTypes.fetch("http")

    keys = Enum.map(StepTypes.infos(), & &1.key)
    assert Enum.take(keys, 6) == ~w(http health_check delay condition approval question)
    assert "test.ping" in keys
  end

  test "the core's step types are there with no plugin at all" do
    assert {:ok, MishkaAutomation.StepTypes.Http} = StepTypes.fetch("http")
    assert length(StepTypes.all()) >= 6
  end
end
