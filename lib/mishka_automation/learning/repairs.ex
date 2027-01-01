# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Repairs do
  @moduledoc """
  The repaired checks of one piece of work on their way to the lesson writer (#423): the plugins of
  `"automation:lessons:evidence"` (`MishkaAutomation.Events.lessons_evidence/0`) may drop one or add their own, then the
  writer reads each, one after another (`MishkaAutomation.Learning.Writer.review/1`).

  What a plugin adds is a `MishkaAutomation.Learning.Repair` of the same site and project; anything else it answers is
  left out. One that raises changes nothing. At most ten are read.
  """

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Events
  alias MishkaAutomation.Learning.{Repair, Writer}
  alias MishkaAutomation.LessonReview

  @most 10

  @doc "Has the lesson writer of `site_id` read `repairs`, and answers what came of each; nothing for none."
  @spec read([Repair.t()], String.t()) :: [LessonReview.t()]
  def read([], _site_id), do: []

  def read([%{project_id: project_id} | _more] = repairs, site_id) do
    repairs
    |> picked(site_id)
    |> Enum.filter(&match?(%Repair{site_id: ^site_id, project_id: ^project_id}, &1))
    |> Enum.take(@most)
    |> Enum.flat_map(fn repair ->
      case Writer.review(repair) do
        {:ok, review} -> [review]
        :there -> []
      end
    end)
  end

  defp picked(repairs, site_id) do
    case Hooks.call(Events.lessons_evidence(), %{site_id: site_id, repairs: repairs}, site_id) do
      %{repairs: kept} when is_list(kept) -> kept
      _raised_or_cannot_run -> repairs
    end
  end
end
