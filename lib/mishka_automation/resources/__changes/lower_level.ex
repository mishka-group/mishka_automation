# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LowerLevel do
  @moduledoc """
  Lowers a workflow's autonomy level to `:level`, never raising it: a workflow already at or under
  that level stays as it is, with the end it has. The draft's own level follows, so the next publish
  keeps it, and the level it arrives at has the end it had when the workflow was raised from it
  (`MishkaAutomation.Workflow.RaiseBack.put_end/2`). The level and the draft are the workflow's newest
  (`MishkaAutomation.Resources.Changes.Draft.put_newest/3`), so a level that dropped meanwhile stays
  dropped. Raising a level needs its evidence
  (`MishkaAutomation.Resources.Changes.RaiseLevel`), never here.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Workflow.RaiseBack

  @impl true
  def change(changeset, _opts, _context) do
    level = min(changeset.data.level, Changeset.get_argument(changeset, :level))

    changeset
    |> Draft.put_newest(&Draft.in_block(&1.draft, "limits", "level", min(&1.level, level)))
    |> Changeset.force_change_attributes(%{
      level: level,
      level_reason: Changeset.get_argument(changeset, :reason)
    })
    |> ends(level)
  end

  defp ends(%{data: %{level: level}} = changeset, level), do: changeset
  defp ends(changeset, level), do: RaiseBack.put_end(changeset, level)
end
