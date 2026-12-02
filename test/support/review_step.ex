# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.ReviewSteps do
  @moduledoc "The work test steps (`MishkaAutomation.Test.Plugins.WorkSteps`) and the review step."
  def call(data) do
    {:reply, %{types: types} = with_work} = MishkaAutomation.Test.Plugins.WorkSteps.call(data)
    {:reply, %{with_work | types: types ++ [MishkaAutomation.Test.Review]}}
  end
end

defmodule MishkaAutomation.Test.Review do
  @moduledoc """
  A step type for engine tests that asks for changes the way a person's card would: while the
  run's `input.back_to` names a step it answers `"changes"` with `"back_to"`, so the engine sends
  the run back there; with no `back_to` it answers `ok`.
  """
  use MishkaAutomation.StepType, key: "test.review", kind: :check, effect: :none, outcomes: ["ok"]

  @impl MishkaAutomation.StepType
  def label, do: "Review"

  @impl MishkaAutomation.StepType
  def summary, do: "Asks for changes."

  @impl Jido.Action
  def run(%{input: input}, _context) do
    case get_in(input, ["input", "back_to"]) do
      nil -> {:ok, %{outcome: "ok", output: %{}}}
      to -> {:ok, %{outcome: "changes", output: %{"back_to" => to}}}
    end
  end
end
