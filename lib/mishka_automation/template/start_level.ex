# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.StartLevel do
  @moduledoc """
  The level a workflow made from a shipped template starts at (ADR 0061), read from the draft it
  makes and from no list of names.

  Level 2, where a step that reads or can be undone runs alone, when the draft itself asks a person
  before it changes anything: it has an approval step, and no way from a start of it reaches a step
  that changes something, by what the step is (`MishkaAutomation.Trust.Gate`) or by what an agent's
  tools can do, without a yes to one. Level 1, where every step asks, for any other draft: one that
  changes something first, one with no approval, and one whose approval takes silence for a yes.
  """

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.Draft

  @doc "The level a workflow of `draft` (a map, as a template makes it) starts at on `site_id`."
  @spec of(map(), String.t() | nil) :: 1 | 2
  def of(draft, site_id) do
    with {:ok, %{"steps" => [first | _] = steps} = built} <- Draft.compile(draft, site_id),
         true <- Enum.any?(steps, &asks?/1),
         starts = for(%{"entry" => id} when is_binary(id) <- built["triggers"], do: id),
         by_id = Map.new(steps, &{&1["id"], &1}),
         unasked = Gate.before_yes([first["id"] | starts], by_id, Gate.ways(built), &asks?/1),
         false <- Enum.any?(unasked, &changes?(by_id[&1], site_id)) do
      2
    else
      _asks_every_time -> 1
    end
  end

  # A step that waits for a person's yes or no, whose silence is no yes.
  defp asks?(step) do
    with true <- Gate.approved?(step, "approved"),
         {:ok, module} <- Plugins.fetch(:step_types, step["type"]),
         true <- function_exported?(module, :timeout_outcome, 1),
         {:ok, settings} <- Plugins.values(module).settings.builder(step["settings"] || %{}) do
      not Gate.approved?(step, module.timeout_outcome(settings))
    else
      _not_told -> false
    end
  end

  # A step whose type is gone cannot be told, so it counts as one that changes something.
  defp changes?(step, site_id) do
    facts = Gate.of(step, site_id)
    reach = StepType.reach(%{type: step["type"], settings: step["settings"]}, site_id)

    Plugins.fetch(:step_types, step["type"]) == :error or is_binary(facts.risk_class) or
      Gate.kind(facts) not in [nil, "read"] or reach != :none
  end
end
