# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Secret do
  @moduledoc """
  A webhook trigger's secret: made once (32 random bytes, URL-safe), shown once to the person who
  made it, and kept only sealed on the trigger's row, the way the core keeps a `:secret` setting
  (`Phoenix.Token.encrypt/4` with the endpoint's `secret_key_base`). A page shows its first eight
  characters (`hint/1`) and never the rest.

  `signature/3` is the one a sender makes: the hex HMAC-SHA256 of `"<timestamp>.<raw body>"` with
  the secret, sent as `x-mishka-signature: sha256=<hex>` beside `x-mishka-timestamp: <unix seconds>`.
  """

  @salt "mishka automation trigger secret"
  @hint 8

  @doc "A new secret."
  @spec new() :: String.t()
  def new, do: 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  @doc "The first characters of `secret`, the part an address and a page show."
  @spec hint(String.t()) :: String.t()
  def hint(secret), do: String.slice(secret, 0, @hint)

  @doc "`secret` sealed for its row."
  @spec seal(String.t()) :: String.t()
  def seal(secret), do: Phoenix.Token.encrypt(endpoint(), @salt, secret)

  @doc "The secret a row keeps, opened; nil when none is kept or the server's key changed since."
  @spec open(String.t() | nil) :: String.t() | nil
  def open(sealed) when is_binary(sealed) and sealed != "" do
    case Phoenix.Token.decrypt(endpoint(), @salt, sealed, max_age: :infinity) do
      {:ok, secret} when is_binary(secret) -> secret
      _unreadable -> nil
    end
  end

  def open(_none), do: nil

  @doc "The signature of `body` sent at `timestamp` (unix seconds, as text), in lowercase hex."
  @spec signature(String.t(), String.t(), binary()) :: String.t()
  def signature(secret, timestamp, body),
    do:
      :hmac |> :crypto.mac(:sha256, secret, "#{timestamp}.#{body}") |> Base.encode16(case: :lower)

  defp endpoint, do: Application.fetch_env!(:mishka_cms_core, :endpoint)
end
