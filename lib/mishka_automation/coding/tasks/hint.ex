# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Hint do
  @moduledoc """
  Keeps the hint of a coding task that starts again as a message its next agent reads with its first
  call: of the person who gave it (`MishkaAutomation.CodingMessage :hint`), or with
  `from: :workflow` of the workflow whose later step sent the work back (`:sent_back`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.CodingMessage

  @impl true
  def change(changeset, opts, context) do
    case Changeset.get_argument(changeset, :hint) do
      hint when is_binary(hint) and hint != "" ->
        Changeset.after_action(changeset, &keep(&1, &2, said(opts[:from], hint, context.actor)))

      _none ->
        changeset
    end
  end

  defp said(:workflow, hint, _actor), do: {:sent_back, %{text: hint}}
  defp said(_person, hint, actor), do: {:hint, %{text: hint, person_id: actor && actor.id}}

  defp keep(_changeset, task, {action, said}) do
    given = Map.put(said, :task_id, task.id)

    with {:ok, _message} <-
           CodingMessage
           |> Changeset.for_create(action, given, tenant: task.site_id, authorize?: false)
           |> Ash.create(),
         do: {:ok, task}
  end
end
