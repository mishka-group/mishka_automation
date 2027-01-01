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

  @typedoc """
  Why a draft starts at level 1: no step of it waits for a person's yes, or the step of this name
  changes something before one does.
  """
  @type why :: :no_yes | {:changes_first, String.t()}

  @doc "The level a workflow of `draft` (a map, as a template makes it) starts at on `site_id`."
  @spec of(map(), String.t() | nil) :: 1 | 2
  def of(draft, site_id), do: if(why(draft, site_id), do: 1, else: 2)

  @doc "Why a workflow of `draft` starts at level 1 on `site_id`; nil when it starts at level 2."
  @spec why(map(), String.t() | nil) :: why() | nil
  def why(draft, site_id) do
    with {:ok, %{"steps" => [first | _] = steps} = built} <- Draft.compile(draft, site_id),
         true <- Enum.any?(steps, &Gate.waits_for_yes?/1),
         starts = for(%{"entry" => id} when is_binary(id) <- built["triggers"], do: id),
         by_id = Map.new(steps, &{&1["id"], &1}),
         unasked =
           Gate.before_yes(
             [first["id"] | starts],
             by_id,
             Gate.ways(built),
             &Gate.waits_for_yes?/1
           ),
         nil <- Enum.find(unasked, &changes?(by_id[&1], site_id)) do
      nil
    else
      id when is_binary(id) -> {:changes_first, name(draft, id)}
      _no_yes -> :no_yes
    end
  end

  defp name(%{"steps" => steps}, id),
    do: Enum.find_value(steps, id, &(&1["id"] == id && &1["name"]))

  # A step whose type is gone cannot be told, so it counts as one that changes something.
  defp changes?(step, site_id) do
    facts = Gate.of(step, site_id)
    reach = StepType.reach(%{type: step["type"], settings: step["settings"]}, site_id)

    Plugins.fetch(:step_types, step["type"]) == :error or is_binary(facts.risk_class) or
      Gate.kind(facts) not in [nil, "read"] or reach != :none
  end
end
