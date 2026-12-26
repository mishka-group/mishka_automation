# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.EndAgent do
  @moduledoc """
  Ends an agent's client (`MishkaAutomation.HubClient`) when the OAuth server ended its tokens
  (`MishkaAutomation.HubOAuthToken`), so the hub's lists say what is true: the agent signed itself
  out (`POST /oauth/revoke`, as `claude mcp logout` sends), or one of its refresh tokens was used
  twice.

  This is the way the library gives for it ("Reacting to revocation" in
  `AshAuthentication.Oauth2Server`): the changeset of its `:revoke` says why, as
  `oauth2_server.revocation_reason`. A `:revoke` with no such reason is the hub's own
  (`MishkaAutomation.Resources.Changes.HubEndSignIn`), whose client is ended already.

  It runs once the tokens are ended, one time for each token of the sign-in; the first ends the
  client and the others find none (`MishkaAutomation.Hub.SignIns.ended/3`). It never raises: the
  tokens stay ended whatever becomes of the row.
  """

  use Ash.Notifier

  alias Ash.Notifier.Notification
  alias MishkaAutomation.Hub.SignIns

  @impl true
  def notify(%Notification{
        action: %{name: :revoke},
        data: %{chain_id: sign_in, site_id: site_id},
        changeset: %{context: %{oauth2_server: %{revocation_reason: reason}}}
      })
      when reason in [:revoke_endpoint, :reuse_detected],
      do: SignIns.ended(site_id, sign_in, reason)

  def notify(%Notification{}), do: :ok
end
