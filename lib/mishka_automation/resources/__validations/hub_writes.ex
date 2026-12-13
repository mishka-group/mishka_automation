# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubWrites do
  @moduledoc """
  Lets an MCP hub client change things (`read_only: false`) only when both the person who makes
  or rescopes it and the person it acts as are a master or staff of the client's site
  (`MishkaAutomation.Hub.Caller.staff_of?/2`: holds anything under `admin:dashboard`). A site user
  stays read only, whoever makes the key, a master included (#169). Anyone else, and no actor, gets
  a read-only client.

  The person it acts as is read here only when a rescope (`:change_scope`) opens writes on another
  person's client: one read of them and their permissions. A new key that names another person
  (`user_id`) is checked by `MishkaAutomation.Resources.Validations.HubActsAs`, which reads that
  person already, through `acting_person/3`.

  The client is still capped by its person: every call runs as that person on that one site
  (`MishkaAutomation.Hub.Call`), so a key never does more than they hold.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Caller
  alias MishkaCmsCore.Accounts.User

  @impl true
  def validate(changeset, _opts, context) do
    case Ash.Changeset.get_attribute(changeset, :read_only) do
      false -> writes(changeset, context.actor, site_id(changeset))
      _read_only -> :ok
    end
  end

  defp writes(changeset, actor, site_id) do
    case Caller.staff_of?(actor, site_id) do
      true ->
        changeset |> person_id(actor) |> person(actor, changeset, site_id)

      false ->
        {:error,
         field: :read_only,
         message: gettext("Only staff of this site may make a key that changes things.")}
    end
  end

  defp person_id(%{action_type: :create} = changeset, actor),
    do: Ash.Changeset.get_argument(changeset, :user_id) || actor.id

  defp person_id(changeset, _actor), do: changeset.data.user_id

  defp person(user_id, %{id: user_id}, _changeset, _site_id), do: :ok
  defp person(_user_id, _actor, %{action_type: :create}, _site_id), do: :ok

  defp person(user_id, _actor, changeset, site_id) do
    case Ash.get(User, user_id, load: [permissions: [:name]], authorize?: false) do
      {:ok, person} -> acting_person(changeset, person, site_id)
      {:error, _gone} -> refused()
    end
  end

  @doc """
  Whether `person`, whom the client of `changeset` acts as, may hold it on `site_id`: always for a
  read-only client, and for one that changes things only when they are a master or staff of the
  site. `person` carries its `:permissions`.
  """
  @spec acting_person(Ash.Changeset.t(), map(), String.t() | nil) :: :ok | {:error, keyword()}
  def acting_person(changeset, person, site_id) do
    case {Ash.Changeset.get_attribute(changeset, :read_only), Caller.staff_of?(person, site_id)} do
      {false, false} -> refused()
      _may_hold -> :ok
    end
  end

  defp refused, do: {:error, field: :read_only, message: only_staff()}

  @doc "The sentence a key that changes things is refused with when its person is a site user."
  @spec only_staff() :: String.t()
  def only_staff, do: gettext("Only staff of this site may hold a key that changes things.")

  defp site_id(changeset),
    do: Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant
end
