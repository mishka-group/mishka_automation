# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChannelLinkCodeMake do
  @moduledoc """
  Makes the code of a new `MishkaAutomation.ChannelLinkCode`: its hash is kept, its end is `minutes` from
  now (or the `until` it was given), and the code is in the metadata `code` of the row, which only this one answer has.

  The person is somebody of the account's site, or whoever makes it, and nobody who may do more than
  they (`MishkaAutomation.Channels.People.may_link?/2`): two reads, the account and the person. A run
  that acts for a person makes none, since whoever holds the code acts as them. A code for whoever has it
  (`whom: :any`) names nobody and has its `uses`.

  With `email: true` a code for a person also goes to the address of their account on the site once it is kept
  (`MishkaAutomation.Channels.CodeMail`), and the metadata `mailed` says where to; a site that can send no email
  refuses it.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.ChannelAccount
  alias MishkaAutomation.Channels.{CodeMail, People}
  alias MishkaAutomation.Engine.Origin
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Mail

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    {code, hash} = People.new_code()

    changeset
    |> Changeset.force_change_attributes(%{code_hash: hash, until: until(changeset)})
    |> for_whom(Changeset.get_argument(changeset, :whom))
    |> Changeset.before_action(&allowed(&1, actor))
    |> Changeset.after_action(fn _changeset, row ->
      {:ok, Ash.Resource.put_metadata(row, :code, code)}
    end)
    |> Changeset.after_transaction(&mailed(&1, &2, actor))
  end

  defp until(changeset) do
    case Changeset.fetch_argument(changeset, :minutes) do
      {:ok, minutes} -> DateTime.add(DateTime.utc_now(), minutes, :minute)
      :error -> Changeset.get_attribute(changeset, :until)
    end
  end

  defp for_whom(changeset, :any),
    do:
      Changeset.force_change_attributes(changeset, %{
        user_id: nil,
        uses: Changeset.get_argument(changeset, :uses)
      })

  defp for_whom(changeset, _one), do: changeset

  defp mailed(changeset, {:ok, row}, actor) do
    case changeset.context[:mail_to] do
      %{account: account, person: person} ->
        sent = CodeMail.send_code(row, row.__metadata__.code, account, person, actor)
        to = if match?({:ok, %{}}, sent), do: to_string(person.email)
        {:ok, Ash.Resource.put_metadata(row, :mailed, to)}

      _not_asked ->
        {:ok, row}
    end
  end

  defp mailed(_changeset, refused, _actor), do: refused

  defp allowed(changeset, actor) do
    site_id = changeset.tenant || Changeset.get_attribute(changeset, :site_id)
    account = account(Changeset.get_attribute(changeset, :account_id), site_id)

    cond do
      Origin.in_run?(actor, changeset) ->
        refused(changeset, :user_id, gettext("A person makes a link code, never a run."))

      is_nil(account) ->
        refused(changeset, :account_id, gettext("This chat account is not connected."))

      Changeset.get_argument(changeset, :whom) == :any ->
        changeset

      true ->
        for_one(changeset, account, site_id, actor)
    end
  end

  defp for_one(changeset, account, site_id, actor) do
    person = person(Changeset.get_attribute(changeset, :user_id), site_id, actor)
    mail? = Changeset.get_argument(changeset, :email) == true

    cond do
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

      mail? and not Mail.configured?(site_id) ->
        refused(changeset, :email, gettext("This site can send no email now."))

      mail? ->
        Changeset.put_context(changeset, :mail_to, %{account: account, person: person})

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
