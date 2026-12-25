# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StartShare do
  @moduledoc """
  Makes the draft of the workflow a version that is not live and lets it take a share of the new runs
  (`MishkaAutomation.VersionShare :start`), or refuses it with why it cannot
  (`MishkaAutomation.Learning.Share.begun/3`). All of it is in the action's own transaction.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Learning.Share

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Changeset.before_action(fn changeset ->
      yes = Map.new([:acts, :unshadowed], &{&1, Changeset.get_argument(changeset, &1) == true})

      changeset
      |> Changeset.get_attribute(:workflow_id)
      |> Share.begun(yes, %{site_id: changeset.tenant, actor: context.actor})
      |> put(changeset)
    end)
    |> Changeset.after_action(fn _changeset, share -> Share.set(share) end)
  end

  defp put({:ok, fields}, changeset), do: Changeset.force_change_attributes(changeset, fields)

  defp put({:error, field, sentence}, changeset),
    do: Changeset.add_error(changeset, field: field, message: sentence)
end
