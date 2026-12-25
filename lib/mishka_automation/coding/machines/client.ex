# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Client do
  @moduledoc """
  What a machine's write does to the hub client its agent signs in with, in the same transaction:

    * `to: :hold`: the client ends now, and the machine keeps when it would have ended;
    * `to: :release`: the client has that time back;
    * `to: :revoke`: the client is revoked for good;
    * `to: :replace`: so is the one before, when the machine gets another.

  A machine unpaired with its key kept (`key_kept`) leaves the client as it is.

  The hub's own door reads the client on every call, so each is felt at the next one, with no
  query of ours there. A machine with no hub client changes nothing.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.HubClient
  alias MishkaCmsCore.Localized

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def init(opts) do
    case opts[:to] in [:hold, :release, :revoke, :replace] do
      true -> {:ok, opts}
      false -> {:error, "to must be :hold, :release, :revoke or :replace"}
    end
  end

  @impl true
  def change(changeset, [to: to], _context),
    do: Changeset.before_action(changeset, &on_client(&1, to))

  defp on_client(%{data: %{hub_client_id: nil}} = changeset, _to), do: changeset

  defp on_client(changeset, to) do
    case Changeset.get_attribute(changeset, :key_kept) do
      true -> changeset
      false -> on_live(changeset, to)
    end
  end

  defp on_live(%{data: machine} = changeset, to) do
    case Ash.get(HubClient, machine.hub_client_id, tenant: machine.site_id, authorize?: false) do
      {:ok, %{revoked_at: nil} = client} ->
        client |> done(to, machine) |> kept(changeset, client, to)

      _gone ->
        changeset
    end
  end

  defp done(client, :hold, _machine), do: ends(client, DateTime.utc_now())

  defp done(client, :release, %{client_ended_from: %DateTime{} = ends_at}),
    do: ends(client, ends_at)

  defp done(client, :release, _machine), do: {:ok, client}

  defp done(client, :revoke, _machine),
    do:
      write(client, :revoke, %{
        why: Localized.plain("default", gettext_noop("Its machine was unpaired."))
      })

  defp done(client, :replace, _machine),
    do:
      write(client, :revoke, %{
        why: Localized.plain("default", gettext_noop("Its machine signs in anew."))
      })

  defp ends(client, ends_at), do: write(client, :end_at, %{ends_at: ends_at})

  # Revoking tells the open editors after its transaction, which here is the machine's: no harm
  # done should that one fail, so it warns of nothing.
  defp write(client, action, params) do
    client
    |> Changeset.for_update(action, params, tenant: client.site_id, authorize?: false)
    |> Changeset.set_context(%{warn_on_transaction_hooks?: false})
    |> Ash.update()
  end

  defp kept({:ok, _written}, changeset, client, :hold),
    do: Changeset.force_change_attribute(changeset, :client_ended_from, client.ends_at)

  defp kept({:ok, _written}, changeset, _client, _to),
    do: Changeset.force_change_attribute(changeset, :client_ended_from, nil)

  defp kept({:error, error}, changeset, _client, _to), do: Changeset.add_error(changeset, error)
end
