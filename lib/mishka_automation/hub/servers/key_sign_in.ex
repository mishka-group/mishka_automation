# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.KeySignIn do
  @moduledoc """
  The `key` sign-in of an outside server (`MishkaAutomation.Hub.ServerAuth`): one shared key for
  every call, sealed on the server's row (`seal/1`, the core's `MishkaCmsCore.Settings.seal/2`
  under its own purpose) and opened only for the request it signs, after the door's checks. It is
  sent in the server's `key_header`: as `Bearer <key>` in `Authorization`, as it is in any other
  header. No model, agent, log line, broadcast or call log row ever holds it.

  A server that refuses the key answers the call with a sentence (`:key_refused`); the key is not
  sent again.
  """

  @behaviour MishkaAutomation.Hub.ServerAuth
  @behaviour AshAi.Mcp.Client.Auth

  @salt "mishka_automation hub server key"

  @doc "`key` sealed for a server's row."
  @spec seal(String.t()) :: String.t() | nil
  def seal(key), do: MishkaCmsCore.Settings.seal(key, @salt)

  @doc "The first letters of `key`, to tell keys apart: four, then dots."
  @spec hint(String.t()) :: String.t()
  def hint(key), do: String.slice(key, 0, 4) <> "••••"

  @impl MishkaAutomation.Hub.ServerAuth
  def auth(server, _user), do: {__MODULE__, header: server.key_header, sealed: server.sealed_key}

  @impl MishkaAutomation.Hub.ServerAuth
  def per_person?, do: false

  @impl AshAi.Mcp.Client.Auth
  def headers(_url, opts) do
    case MishkaCmsCore.Settings.open(opts[:sealed], @salt) do
      nil -> {:error, :key_missing}
      key -> {:ok, [{String.downcase(opts[:header]), value(opts[:header], key)}]}
    end
  end

  @impl AshAi.Mcp.Client.Auth
  def handle_challenge(_url, _challenge, _opts), do: {:error, :key_refused}

  defp value(header, key) do
    case String.downcase(header) do
      "authorization" -> "Bearer " <> key
      _other -> key
    end
  end
end
