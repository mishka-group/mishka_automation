# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubKey do
  @moduledoc """
  Gives a `MishkaAutomation.HubClient` a new access key: a `MishkaAutomation.HubKey` row made by
  `ash_authentication`'s `api_key` strategy, inside the client's own transaction. The client's
  `prefix` becomes the key's first 12 letters (`MishkaAutomation.Hub.Key.prefix/1`), and the clear
  key is put in the saved client's metadata as `token`, the only place it ever is.

    * On `:issue` and `:master_issue` the key is made after the client is written, then the
      prefix is written: three writes in all.
    * On `:rotate` the old keys go first. With `overlap_minutes` 0 every key of the client is
      deleted, so the old one stops at once; above 0 the current key retires that many minutes
      from now (`MishkaAutomation.HubKey :retire`) and keeps signing in until then, and keys whose
      time has passed are deleted. Then the new key is made and the prefix is written with the
      rotate's own update. `overlap_minutes` unset is the site's own
      (`MishkaAutomation.Hub.Settings.rotate_overlap_minutes/1`, 0 unless set). Another person than
      the one the client acts as becomes its maker (`made_by_id`), since they were given the new key:
      it works as one they made for that person (`MishkaAutomation.Hub.Auth`).

  A rotate holds the client's row until it is kept, so of two at the same moment the second waits,
  ends the key the first one gave and leaves its own: one live key, whoever was last. One that
  waited while the client was revoked gives none.

  The key rows are written by the system (`authorize?: false`): no actor may write one
  (`MishkaAutomation.HubKey`'s policies); the client's own action has already been authorized.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Hub.{Key, Settings}
  alias MishkaAutomation.{HubClient, HubKey}

  @impl true
  def change(%Ash.Changeset{action_type: :create} = changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, client ->
      with {:ok, key} <- issue(client.id),
           token = key.__metadata__.plaintext_api_key,
           {:ok, client} <- note_prefix(client, token) do
        {:ok, Ash.Resource.put_metadata(client, :token, token)}
      end
    end)
  end

  def change(%Ash.Changeset{action_type: :update} = changeset, _opts, context) do
    changeset
    |> made_by(context.actor)
    |> Ash.Changeset.before_action(&rotated/1)
    |> Ash.Changeset.after_action(fn changeset, client ->
      {:ok, Ash.Resource.put_metadata(client, :token, changeset.context.hub_key_token)}
    end)
  end

  defp made_by(%{data: %{user_id: user_id}} = changeset, %{id: id}) when id != user_id,
    do: Ash.Changeset.force_change_attribute(changeset, :made_by_id, id)

  defp made_by(changeset, _its_person), do: changeset

  defp rotated(changeset) do
    client = changeset.data

    overlap =
      Ash.Changeset.get_argument(changeset, :overlap_minutes) ||
        Settings.rotate_overlap_minutes(client.site_id)

    with :ok <- held(client),
         :ok <- retire(client.id, overlap),
         {:ok, key} <- issue(client.id) do
      token = key.__metadata__.plaintext_api_key

      changeset
      |> Ash.Changeset.force_change_attribute(:prefix, Key.prefix(token))
      |> Ash.Changeset.put_context(:hub_key_token, token)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp held(client) do
    HubClient
    |> Ash.Query.filter(id == ^client.id and is_nil(revoked_at))
    |> Ash.Query.select([:id])
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(tenant: client.site_id, authorize?: false)
    |> case do
      {:ok, %HubClient{}} -> :ok
      {:ok, nil} -> {:error, gettext("A revoked key cannot be rotated.")}
      {:error, error} -> {:error, error}
    end
  end

  defp issue(client_id) do
    HubKey
    |> Ash.Changeset.for_create(:issue, %{client_id: client_id}, authorize?: false)
    |> Ash.create()
  end

  defp note_prefix(client, token) do
    client
    |> Ash.Changeset.for_update(:note_prefix, %{prefix: Key.prefix(token)},
      authorize?: false,
      tenant: client.site_id
    )
    |> Ash.update()
  end

  defp retire(client_id, 0),
    do: HubKey |> Ash.Query.filter(client_id == ^client_id) |> destroy()

  defp retire(client_id, minutes) do
    now = DateTime.utc_now()

    with :ok <-
           HubKey
           |> Ash.Query.filter(client_id == ^client_id and retires_at <= ^now)
           |> destroy() do
      HubKey
      |> Ash.Query.filter(client_id == ^client_id and is_nil(retires_at))
      |> Ash.bulk_update(:retire, %{retires_at: DateTime.add(now, minutes, :minute)},
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true
      )
      |> done()
    end
  end

  defp destroy(query) do
    query
    |> Ash.bulk_destroy(:destroy, %{},
      authorize?: false,
      strategy: [:atomic, :stream],
      return_errors?: true
    )
    |> done()
  end

  defp done(%Ash.BulkResult{status: :success}), do: :ok
  defp done(%Ash.BulkResult{errors: errors}), do: {:error, errors}
end
