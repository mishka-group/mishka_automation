# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubLeaveEditors do
  @moduledoc """
  When a key or an agent's sign-in is revoked (`MishkaAutomation.HubClient :revoke`), takes its
  agent off every editor it is on at once, once the revoke is kept: with mishka_cms_builder
  installed, `MishkaCmsBuilder.AgentPresence.forget_client/1`, so nobody's activity line keeps a
  row of an agent that can no longer call. Without the builder nothing happens.

  A caller that revokes clients inside its own transaction (an MCP removed or opened to anyone,
  `MishkaAutomation.Resources.Changes.HubMcpRemove` and `HubMcpOpened`) runs the revoke with
  `by_caller/0` in its context and adds `after_commit/1` to its own changeset: the agents leave
  once the caller's transaction is kept, never before it and never when it rolls back.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomation.HubClient

  @presence MishkaCmsBuilder.AgentPresence

  @impl true
  def change(%{context: %{hub_leave_editors: :by_caller}} = changeset, _opts, _context),
    do: changeset

  def change(changeset, _opts, _context) do
    Ash.Changeset.after_transaction(changeset, fn
      _changeset, {:ok, client} ->
        left(client.id)
        {:ok, client}

      _changeset, failed ->
        failed
    end)
  end

  @doc """
  The context of a `:revoke` run inside a caller's transaction: the revoke leaves the editors to
  the caller's `after_commit/1`.
  """
  @spec by_caller() :: map()
  def by_caller, do: %{hub_leave_editors: :by_caller}

  @doc """
  Revokes every live key and agent sign-in of `mcp`'s address with `reason`, through the client's
  own `:revoke`, only those that act as `user_id` when it is given; the caller takes their agents off
  the editors (`after_commit/1`).
  """
  @spec revoke_clients(struct(), String.t(), String.t() | nil) :: Ash.BulkResult.t()
  def revoke_clients(mcp, reason, user_id \\ nil) do
    HubClient
    |> Ash.Query.filter(group == ^mcp.key and is_nil(revoked_at))
    |> of_person(user_id)
    |> Ash.bulk_update(:revoke, %{why: String.slice(reason, 0, 300)},
      authorize?: false,
      tenant: mcp.site_id,
      context: by_caller(),
      strategy: [:stream],
      return_records?: true,
      return_errors?: true
    )
  end

  defp of_person(query, nil), do: query
  defp of_person(query, user_id), do: Ash.Query.filter(query, user_id == ^user_id)

  @doc """
  Puts the revoked clients' ids `ids` on `record`, for `after_commit/1` to read once the caller
  is kept.
  """
  @spec revoked(struct(), [String.t()]) :: struct()
  def revoked(record, ids), do: Ash.Resource.put_metadata(record, :revoked_clients, ids)

  @doc """
  Adds to the caller's `changeset` the step that takes the agents of the clients its result
  names (`revoked/2`) off every editor, once its transaction is kept.
  """
  @spec after_commit(Ash.Changeset.t()) :: Ash.Changeset.t()
  def after_commit(changeset) do
    Ash.Changeset.after_transaction(changeset, fn
      _changeset, {:ok, %{__metadata__: %{revoked_clients: ids}}} = kept ->
        Enum.each(ids, &left/1)
        kept

      _changeset, result ->
        result
    end)
  end

  defp left(client_id) do
    case Code.ensure_loaded?(@presence) and is_pid(Process.whereis(@presence)) do
      true -> @presence.forget_client(client_id)
      false -> :ok
    end
  end
end
