# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LessonActive do
  @moduledoc """
  Keeps since when runs read a lesson (`active_since` of a `MishkaAutomation.KnowledgeNote`),
  whichever way it became fresh: approved, brought back, marked fresh. What it changed is counted
  from there (`MishkaAutomation.Learning.Effect`), so one brought back is measured again. A lesson
  held again was never read by the runs after, and has none. Any other note is left alone. No query.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(%{data: %{kind: :lesson}} = changeset, _opts, _context),
    do: Changeset.before_action(changeset, &since/1)

  def change(changeset, _opts, _context), do: changeset

  defp since(%{data: %{state: state}} = changeset) do
    case Changeset.get_attribute(changeset, :state) do
      ^state -> changeset
      :fresh -> Changeset.force_change_attribute(changeset, :active_since, DateTime.utc_now())
      :needs_approval -> Changeset.force_change_attribute(changeset, :active_since, nil)
      _retired -> changeset
    end
  end
end
