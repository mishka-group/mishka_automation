# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.Checklist do
  @moduledoc """
  The checks a person puts on record before a workflow goes up one level (#168), in the words the
  Trust page uses: "What it may touch", "What can go wrong", "Can a check fail without anyone
  noticing", "Undo was tested" and "Ends on" (the person lines of
  `MishkaAutomation.Workflow.Trust`).

  Which of them a move needs is the site's rule for that level (`required/2`): Settings, Autonomy
  levels sets them per level. The Requests table orders its rows by them (`by_level/1`), and a
  request's panel lists only those.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Trust

  @doc "The plain name of a person line of the gate, as the request's checklist names it."
  @spec name(String.t()) :: String.t()
  def name("scope"), do: gettext("What it may touch")
  def name("failures"), do: gettext("What can go wrong")
  def name("silent"), do: gettext("Can a check fail without anyone noticing")
  def name("undo"), do: gettext("Undo was tested")
  def name("expiry"), do: gettext("Ends on")
  def name(line), do: Trust.name(line)

  @doc """
  The person lines a move to `to` needs under the site's `rule` (`MishkaAutomation.Workflow.Trust.rule/1`),
  in the gate's order.
  """
  @spec required(map(), pos_integer()) :: [String.t()]
  def required(rule, to),
    do: Enum.filter(Trust.required_lines(rule, to), &(&1 in Trust.person_lines()))

  @doc """
  The lines each move needs under `rule`, by the level it goes to: `%{two: [...], three: [...],
  four: [...]}`, the arguments of the Requests table's order (`ready_rank`).
  """
  @spec by_level(map()) :: %{two: [String.t()], three: [String.t()], four: [String.t()]}
  def by_level(rule),
    do: %{two: required(rule, 2), three: required(rule, 3), four: required(rule, 4)}
end
