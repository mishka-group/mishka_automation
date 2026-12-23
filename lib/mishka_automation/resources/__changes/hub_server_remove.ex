# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubServerRemove do
  @moduledoc """
  What removing an outside server takes with it (`MishkaAutomation.HubServer :remove`): its
  sealed key and OAuth client, and every person's sign-in there (`MishkaAutomation.HubSignIn`),
  and every card that asks a person about a call of one of its tools
  (`MishkaAutomation.Hub.AskedCard.server_removed/1`), in the same transaction; the row stays for
  its calls in the log.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Hub.AskedCard
  alias MishkaAutomation.HubSignIn

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.force_change_attributes(sealed_key: nil, key_hint: nil, oauth_client: nil)
    |> Changeset.after_action(fn _changeset, server ->
      HubSignIn
      |> Ash.Query.filter(server_id == ^server.id)
      |> Ash.bulk_destroy!(:forget_token, %{},
        authorize?: false,
        tenant: server.site_id,
        strategy: [:atomic, :stream],
        return_errors?: true
      )

      :ok = AskedCard.server_removed(server)
      {:ok, server}
    end)
  end
end
