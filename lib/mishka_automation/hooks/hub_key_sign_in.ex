# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubKeySignIn do
  @moduledoc """
  Signing in to the MCP hub with an access key (`mhub_…`, `MishkaAutomation.Hub.Key`), on
  `"hub:sign_ins"` (`MishkaAutomation.Hub.Auth`): one read of the `MishkaAutomation.HubClient` of
  the key's digest, unique over every site, with its person and their permissions. A token that
  is not a key's shape is left to the next way.
  """

  use MishkaInstaller.Event.Hook, event: "hub:sign_ins", initial: %{priority: 10}

  alias MishkaAutomation.Hub.{Auth, Key}
  alias MishkaAutomation.HubClient

  @impl true
  def call(%{token: token, client: nil} = data) when is_binary(token) do
    case Key.key?(token) do
      true -> {:reply, :halt, %{data | client: client(token)}}
      false -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp client(token) do
    HubClient
    |> Ash.Query.for_read(:by_digest, %{digest: Key.digest(token)}, authorize?: false)
    |> Ash.Query.load(Auth.loads())
    |> Ash.read_one()
    |> case do
      {:ok, %HubClient{kind: :key} = client} -> client
      _none -> nil
    end
  end
end
