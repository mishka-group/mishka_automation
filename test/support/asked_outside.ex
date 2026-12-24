# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AskedOutside do
  @moduledoc """
  A step type for engine tests that waits for an answer from outside its run
  (`MishkaAutomation.Engine.Outside`), under its own stable key, for as many hours as the run's input
  says (`hours`, 24 unless given, none with `"no_end"`). It hands on what it woke with. `tell/1` has
  a process hear which keys were closed.
  """
  use MishkaAutomation.StepType,
    key: "test.outside",
    label: "Outside",
    summary: "Waits for an answer from outside the run.",
    kind: :agent,
    effect: :none,
    repeat: :keyed,
    waits: true,
    sandbox_runs: true,
    outcomes: ["ok", "late"],
    failures: ["late"]

  @impl Jido.Action
  def run(_given, %{resume: %{"timeout" => true}}), do: {:ok, %{outcome: "late", output: %{}}}
  def run(_given, %{resume: %{} = answer}), do: {:ok, %{outcome: "ok", output: answer}}

  def run(%{input: %{"input" => given}}, context) do
    until =
      case given["hours"] || 24 do
        "no_end" -> nil
        hours -> DateTime.add(DateTime.utc_now(), hours, :hour)
      end

    {:ok, %{wait: %{outside: %{key: context.key, for: "a friend", until: until}}}}
  end

  @impl MishkaAutomation.StepType
  def sample(_settings, _context), do: %{"said" => "a sample"}

  @impl MishkaAutomation.StepType
  def outside_closed(key, site_id) do
    case Process.whereis(__MODULE__) do
      nil -> :ok
      pid -> send(pid, {:outside_closed, key, site_id})
    end
  end

  @doc "The calling process hears the closed keys."
  @spec tell() :: true
  def tell, do: Process.register(self(), __MODULE__)
end
