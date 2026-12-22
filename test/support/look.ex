# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Look do
  @moduledoc """
  A step type for engine tests that ends as it is told: `"ok"`, `"empty"` (nothing found, which is
  no failure), `"capped"` or `"no_tools"` (failures of its own), read from its item's `"outcome"`, else from the
  run's `input.outcomes` under its step id.
  """
  use MishkaAutomation.StepType,
    key: "test.look",
    label: "Look",
    summary: "Ends as it is told.",
    kind: :tool,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok", "empty", "capped", "no_tools"],
    failures: ["capped", "no_tools"]

  @impl Jido.Action
  def run(%{input: input}, context) do
    outcome =
      get_in(input, ["item", "outcome"]) ||
        get_in(input, ["input", "outcomes", context[:step_id]]) || "ok"

    {:ok, %{outcome: outcome, output: %{}}}
  end
end
