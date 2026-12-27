# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Eval.Solved do
  @moduledoc """
  The check "Its checks pass" (`coding.solved`) of a case for a coding agent
  (`MishkaAutomation.Coding.Eval.Subject`): the site's own checks passed on the last commits its agent handed
  in. It fails when they said no after the last fix round, and when its agent ended, or was cut off at its limit
  in dollars or minutes, before it handed in work that passes. What the site could not check is no result, and
  never reaches it.
  """

  use MishkaAutomation.Evals.Grader,
    key: "coding.solved",
    label: "Its checks pass",
    summary: "The checks of this site pass on what the agent handed in."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: %{"ended" => ended} = data}, _options, _context) do
    opts = [measure: data["rounds_used"], evidence: Map.take(data, ~w(checks rounds_used rounds))]

    case ended do
      "passed" -> Verdict.pass(passed(data), opts)
      _not_solved -> Verdict.fail(failed(data), opts)
    end
  end

  def grade(_not_a_task, _options, _context),
    do: Verdict.no_result(gettext("This is not the work of a coding agent."))

  defp passed(%{"rounds_used" => 0} = data),
    do: gettext("All {$count} checks passed the first time.", count: length(data["checks"] || []))

  defp passed(%{"rounds_used" => used} = data) do
    gettext(
      ".input {$used :number}\n.match $used\none {{All {$count} checks passed after {$used} fix round.}}\n* {{All {$count} checks passed after {$used} fix rounds.}}",
      count: length(data["checks"] || []),
      used: used
    )
  end

  defp failed(%{"why" => why}) when is_binary(why) and why != "", do: why

  defp failed(data) do
    names = for %{"state" => "failed", "label" => label} <- data["checks"] || [], do: label

    gettext("Failed after its last fix round: {$names}.", names: Enum.join(names, ", "))
  end
end
