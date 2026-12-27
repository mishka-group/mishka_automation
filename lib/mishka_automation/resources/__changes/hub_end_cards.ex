# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubEndCards do
  @moduledoc """
  When a key or an agent's sign-in is revoked (`MishkaAutomation.HubClient :revoke`), ends the
  questions it asked that still wait for a person, in the same transaction: only the client that
  asked can fetch an answer, so a yes would run nothing
  (`MishkaAutomation.Hub.AskedCard.client_gone/2`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Hub.AskedCard

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, client ->
      :ok = AskedCard.client_gone(client, :revoked)
      {:ok, client}
    end)
  end
end
