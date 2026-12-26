# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChannelLinkCodeMake do
  @moduledoc """
  Makes the code of a new `MishkaAutomation.ChannelLinkCode`: its hash is kept, its end is `minutes` from
  now, and the code is in the metadata `code` of the row, which only this one answer has.

  The person is somebody of the account's site, or whoever makes it, and nobody who may do more than
  they (`MishkaAutomation.Channels.People.may_link?/2`): two reads, the account and the person. A run
  that acts for a person makes none, since whoever holds the code acts as them.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.ChannelAccount
  alias MishkaAutomation.Channels.People
  alias MishkaAutomation.Engine.Origin
  alias MishkaCmsCore.Accounts.User

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    {code, hash} = People.new_code()
    until = DateTime.add(DateTime.utc_now(), Changeset.get_argument(changeset, :minutes), :minute)

    changeset
    |> Changeset.force_change_attributes(%{code_hash: hash, until: until})
    |> Changeset.before_action(&allowed(&1, actor))
    |> Changeset.after_action(fn _changeset, row ->
      {:ok, Ash.Resource.put_metadata(row, :code, code)}
    end)
  end

  defp allowed(changeset, actor) do
    site_id = changeset.tenant || Changeset.get_attribute(changeset, :site_id)
    account = account(Changeset.get_attribute(changeset, :account_id), site_id)
    person = person(Changeset.get_attribute(changeset, :user_id), site_id, actor)

    cond do
      Origin.in_run?(actor, changeset) ->
        refused(changeset, :user_id, gettext("A person makes a link code, never a run."))

      is_nil(account) ->
        refused(changeset, :account_id, gettext("This chat account is not connected."))

      is_nil(person) ->
        refused(changeset, :user_id, gettext("Pick a person of this site."))

      not People.may_link?(actor, person) ->
        refused(
          changeset,
          :user_id,
          gettext(
            "They may do more on this site than you, and the code lets who has it act as them. They make their own."
          )
        )

      true ->
        changeset
    end
  end

  defp account(id, site_id) do
    ChannelAccount
    |> Ash.Query.filter(id == ^id and state in [:connected, :paused, :failing])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp person(id, _site_id, %{id: id} = actor), do: actor

  defp person(id, site_id, _actor) do
    User
    |> Ash.Query.filter(id == ^id and site_id == ^site_id)
    |> Ash.read_one!(tenant: nil, authorize?: false)
  end

  defp refused(changeset, field, message),
    do: Changeset.add_error(changeset, field: field, message: message)
end
