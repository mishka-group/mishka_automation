# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.HubServerCall do
  @moduledoc """
  The work of `MishkaAutomation.HubServer`'s `:call_tool`: reads the server in the call's tenant
  (another site's server is not found), refuses an actor of another site, and calls the tool
  through `MishkaAutomation.Hub.Servers.call/4` as the actor. It answers the outside answer as
  data, or `%{"failed" => sentence}` when the server could not answer; the door
  (`MishkaAutomation.Hub.Call`) turns that into a failed call.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.HubServer

  @impl true
  def run(input, _opts, context) do
    actor = context.actor
    tenant = context.tenant

    with true <- own_site?(actor, tenant),
         {:ok, %HubServer{} = server} <-
           Ash.get(HubServer, input.arguments.server_id, authorize?: false, tenant: tenant) do
      case Servers.call(server, actor, input.arguments.tool, input.arguments.arguments || %{}) do
        {:ok, answer} -> {:ok, answer}
        {:error, reason} -> {:ok, %{"failed" => Servers.sentence(reason, server)}}
      end
    else
      _not_here -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  defp own_site?(%{site_id: nil}, tenant), do: is_binary(tenant)
  defp own_site?(%{site_id: site_id}, site_id), do: true
  defp own_site?(_actor, _tenant), do: false
end
