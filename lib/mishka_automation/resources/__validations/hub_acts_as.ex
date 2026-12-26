# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubActsAs do
  @moduledoc """
  Holds whom a new MCP hub client acts as (owner, 2026-12-12): its maker, or, only for a maker who
  holds the hub's manage area, another person of the client's own site who holds no permission
  the maker lacks (`AccessPermissions.beyond/2`). A master as that other person, or one of another site, is refused. One read of
  the person and their permissions, only when another person is named; the same read tells
  whether that person may hold a key that changes things
  (`MishkaAutomation.Resources.Validations.HubWrites.acting_person/3`).

  A new key of a client (`MishkaAutomation.HubClient :rotate`) comes back in clear to whoever asks
  for it, so the same holds for them: their own client's, one they could have made for that person,
  or any for a master. So it does for whoever gives a client another group, more calls a minute or
  lets it change things (`:change_scope`), and for whoever takes one of its own rules away or
  loosens one (`may_give?/2`, `MishkaAutomation.Resources.Changes.HubRuleChanged`).

  With `raised: field` it asks only when the change makes that number bigger.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Validations.HubWrites
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User

  @impl true
  def validate(%{action_type: :update} = changeset, opts, %{actor: %{} = actor}) do
    case raised?(changeset, opts[:raised]) and not may_give?(actor, changeset.data) do
      true -> refused()
      false -> :ok
    end
  end

  def validate(changeset, _opts, %{actor: %{id: actor_id} = actor}) do
    case Ash.Changeset.get_attribute(changeset, :user_id) do
      ^actor_id ->
        :ok

      user_id ->
        another(
          changeset,
          actor,
          user_id,
          changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id)
        )
    end
  end

  def validate(_changeset, _opts, _context), do: refused()

  @doc """
  Whether `actor` may give `client` more than it has: their own client, one they could have made
  for its person, or any for a master. One read of the person and their permissions, only for
  another person's.
  """
  @spec may_give?(map(), %{user_id: String.t(), site_id: String.t()}) :: boolean()
  def may_give?(%{site_id: nil}, _client), do: true
  def may_give?(%{id: id}, %{user_id: id}), do: true

  def may_give?(actor, %{user_id: user_id, site_id: site_id}),
    do: match?({:ok, _person}, person(actor, user_id, site_id))

  defp raised?(_changeset, nil), do: true

  defp raised?(%{data: data} = changeset, field),
    do: Ash.Changeset.get_attribute(changeset, field) > Map.fetch!(data, field)

  defp another(changeset, actor, user_id, site_id) do
    case person(actor, user_id, site_id) do
      {:ok, person} -> HubWrites.acting_person(changeset, person, site_id)
      :refused -> refused()
    end
  end

  # The person of the site a client of `actor` may act as, with their permissions.
  defp person(actor, user_id, site_id) do
    with true <-
           AccessPermissions.match?(actor, %{}, permissions: MishkaAutomation.HubClient.manage()),
         {:ok, %{site_id: ^site_id} = person} when is_binary(site_id) <-
           Ash.get(User, user_id, load: [permissions: [:name]], authorize?: false),
         [] <- AccessPermissions.beyond(actor, Enum.map(person.permissions, & &1.name)) do
      {:ok, person}
    else
      _refused -> :refused
    end
  end

  defp refused,
    do:
      {:error,
       field: :user_id,
       message:
         gettext(
           "A key may act only as you, or as a person of this site with no more permissions than yours."
         )}
end
