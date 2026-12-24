# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Hint do
  @moduledoc """
  Keeps the hint of a coding task that starts again as a message of the person who gave it, which
  its next agent reads with its first call (`MishkaAutomation.CodingMessage :hint`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.CodingMessage

  @impl true
  def change(changeset, _opts, context) do
    case Changeset.get_argument(changeset, :hint) do
      hint when is_binary(hint) and hint != "" ->
        Changeset.after_action(changeset, &keep(&1, &2, hint, context.actor))

      _none ->
        changeset
    end
  end

  defp keep(_changeset, task, hint, actor) do
    said = %{task_id: task.id, text: hint, person_id: actor && actor.id}

    with {:ok, _message} <-
           CodingMessage
           |> Changeset.for_create(:hint, said, tenant: task.site_id, authorize?: false)
           |> Ash.create(),
         do: {:ok, task}
  end
end
