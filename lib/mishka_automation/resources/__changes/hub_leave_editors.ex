# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubLeaveEditors do
  @moduledoc """
  When a key or an agent's sign-in is revoked (`MishkaAutomation.HubClient :revoke`), takes its
  agent off every editor it is on at once, once the revoke is kept: with mishka_cms_builder
  installed, `MishkaCmsBuilder.AgentPresence.forget_client/1`, so nobody's activity line keeps a
  row of an agent that can no longer call. Without the builder nothing happens.
  """

  use Ash.Resource.Change

  @presence MishkaCmsBuilder.AgentPresence

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_transaction(changeset, fn
      _changeset, {:ok, client} ->
        left(client.id)
        {:ok, client}

      _changeset, failed ->
        failed
    end)
  end

  defp left(client_id) do
    case Code.ensure_loaded?(@presence) and is_pid(Process.whereis(@presence)) do
      true -> @presence.forget_client(client_id)
      false -> :ok
    end
  end
end
