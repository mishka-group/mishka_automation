# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.RefreshTemplate do
  @moduledoc """
  "Update from its workflow" on a saved template (`MishkaAutomation.SavedTemplate`): the draft and
  the sample input are copied again from the workflow it was saved from, read as the person who
  updates it, with every secret dropped exactly as saving does
  (`MishkaAutomation.Resources.Changes.SaveTemplate`).

  A template whose workflow was removed, or whose workflow the person may not read, is refused with
  a sentence that says which, and keeps what it holds.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.{Helpers, SaveTemplate}

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Helpers.foreseen(&refresh(&1, context.actor))
    |> Changeset.before_action(&refresh(&1, context.actor))
  end

  defp refresh(%{data: %{from_workflow_id: nil}} = changeset, _actor) do
    Changeset.add_error(changeset,
      field: :from_workflow_id,
      message: gettext("The workflow it was saved from is gone.")
    )
  end

  defp refresh(changeset, actor) do
    case SaveTemplate.read_workflow(changeset.data.from_workflow_id, actor) do
      {:ok, workflow} ->
        Changeset.force_change_attributes(changeset, SaveTemplate.snapshot(workflow))

      :error ->
        Changeset.add_error(changeset,
          field: :from_workflow_id,
          message: gettext("This workflow is not one you may read.")
        )
    end
  end
end
