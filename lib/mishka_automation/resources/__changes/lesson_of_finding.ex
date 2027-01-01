# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LessonOfFinding do
  @moduledoc """
  `MishkaAutomation.Finding`'s `:write_lesson` and its master twin: keeps the lesson a person wrote from the finding
  (`MishkaAutomation.Knowledge.Lesson.of_finding/3`) in the same transaction and names it on the finding. It waits for a
  person as any lesson, and no model is asked.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.Lesson

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Changeset.before_action(changeset, fn %{data: finding} = changeset ->
      case Lesson.of_finding(finding, Changeset.get_argument(changeset, :text), actor) do
        {:ok, evidence} -> Changeset.force_change_attribute(changeset, :evidence_id, evidence.id)
        {:error, sentence} -> Changeset.add_error(changeset, field: :text, message: sentence)
      end
    end)
  end
end
