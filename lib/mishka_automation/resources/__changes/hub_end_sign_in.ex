# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubEndSignIn do
  @moduledoc """
  When an agent's sign-in is revoked (`MishkaAutomation.HubClient :revoke`), ends every refresh
  token of its family too, in the same transaction, with the OAuth server's own `:revoke`
  (`MishkaAutomation.HubOAuthToken`): the agent can no longer refresh, and its access tokens stop
  at once because its row is revoked. A key has no family, so nothing more happens for it.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomation.HubOAuthToken

  @context %{private: %{ash_authentication?: true}}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, client -> ended(client) end)
  end

  defp ended(%{kind: :agent, sign_in: sign_in, site_id: site_id} = client)
       when is_binary(sign_in) do
    result =
      HubOAuthToken
      |> Ash.Query.filter(chain_id == ^sign_in and is_nil(revoked_at))
      |> Ash.bulk_update(:revoke, %{},
        tenant: site_id,
        context: @context,
        strategy: [:atomic, :stream],
        return_errors?: true
      )

    case result do
      %Ash.BulkResult{status: :success} -> {:ok, client}
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

  defp ended(client), do: {:ok, client}
end
