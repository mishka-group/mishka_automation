# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubKeySignIn do
  @moduledoc """
  Signing in to the MCP hub with an access key (`mhub_…`, `MishkaAutomation.Hub.Key`), on
  `"hub:sign_ins"` (`MishkaAutomation.Hub.Auth`), through `ash_authentication`'s `api_key`
  strategy on `MishkaAutomation.HubClient` (ADR 0034): a key whose checksum or shape is wrong
  reads nothing; a good one reads its `MishkaAutomation.HubKey` row by primary key, then its
  client of `kind: :key` on any site, with its person and their permissions
  (`MishkaAutomation.HubClient.sign_in_loads/0`). A token that does not start with `mhub_` is left
  to the next way.

  The read runs as the system (`authorize?: false`), before an actor exists, as every sign-in
  read of the hub does; the strategy's own context lets it read the key row.
  """

  use MishkaInstaller.Event.Hook, event: "hub:sign_ins", initial: %{priority: 10}

  alias MishkaAutomation.Hub.Key
  alias MishkaAutomation.HubClient

  @impl true
  def call(%{token: token, client: nil} = data) when is_binary(token) do
    case Key.key?(token) do
      true -> {:reply, :halt, %{data | client: client(token)}}
      false -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  @doc """
  The live key client `token` signs in as, with `MishkaAutomation.HubClient.sign_in_loads/0`, or
  nil: whatever the client's state, revoked or ended included, which `MishkaAutomation.Hub.Auth`
  judges after. The strategy is found in `HubClient`'s compiled DSL, with no process call.
  """
  @spec client(String.t()) :: HubClient.t() | nil
  def client(token) do
    HubClient
    |> AshAuthentication.Info.strategy!(:api_key)
    |> AshAuthentication.Strategy.action(:sign_in, %{api_key: token}, authorize?: false)
    |> case do
      {:ok, %HubClient{kind: :key} = client} -> client
      _none -> nil
    end
  end
end
