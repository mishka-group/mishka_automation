# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnownWriter do
  @moduledoc """
  A writer a person knows at a door (`MishkaAutomation.GuardWriter`): the row gets the hash they are counted under, the name
  the list shows and the workflow of their door, all read from the door itself. Once kept or taken away, every server hears it
  (`MishkaAutomation.Guard.Known.changed/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Guard.{Known, Limits}
  alias MishkaAutomation.{People, Trigger}
  alias MishkaCmsCore.Accounts.User

  @impl true
  def change(%{action_type: :create} = changeset, _opts, _context),
    do: changeset |> Changeset.before_action(&written/1) |> told()

  def change(changeset, _opts, _context), do: told(changeset)

  defp told(changeset) do
    Changeset.after_transaction(changeset, fn
      _changeset, {:ok, %{trigger_id: trigger_id} = writer} ->
        :ok = Known.changed(trigger_id)
        {:ok, writer}

      _changeset, refused ->
        refused
    end)
  end

  defp written(%{tenant: site_id} = changeset) do
    with {:ok, trigger} <- trigger(Changeset.get_attribute(changeset, :trigger_id), site_id),
         {:ok, hashed, name} <- writer(changeset, trigger, site_id) do
      Changeset.force_change_attributes(changeset, %{
        workflow_id: trigger.workflow_id,
        writer: Limits.writer(site_id, hashed),
        name: String.slice(name, 0, 200)
      })
    else
      {:error, field, message} -> Changeset.add_error(changeset, field: field, message: message)
    end
  end

  defp trigger(id, site_id) do
    case is_binary(id) && Ash.get(Trigger, id, tenant: site_id, authorize?: false) do
      {:ok, %{removed_at: nil} = trigger} -> {:ok, trigger}
      _none -> {:error, :trigger_id, gettext("This trigger is gone.")}
    end
  end

  defp writer(changeset, %{type: "webhook"} = trigger, _site_id) do
    name = changeset |> Changeset.get_attribute(:name) |> to_string() |> String.trim()

    cond do
      not Limits.checked?(trigger) ->
        {:error, :name,
         gettext(
           "Only a webhook that checks a signature can know a writer: anybody can write a name in the calls of the others."
         )}

      name == "" ->
        {:error, :name, gettext("Write their name as the other system sends it.")}

      true ->
        {:ok, name, name}
    end
  end

  defp writer(changeset, _event, site_id) do
    with id when is_binary(id) <- Changeset.get_attribute(changeset, :user_id),
         {:ok, %{site_id: ^site_id} = person} <- Ash.get(User, id, authorize?: false) do
      {:ok, id, People.display(person) || People.address(person) || id}
    else
      _nobody -> {:error, :user_id, gettext("Pick a person of this site.")}
    end
  end
end
