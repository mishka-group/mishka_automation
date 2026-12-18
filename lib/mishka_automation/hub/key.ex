# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Key do
  @moduledoc """
  The MCP hub's access keys (#172, ADR 0034), made and checked by `ash_authentication`'s `api_key`
  strategy (`MishkaAutomation.HubKey`): `mhub_`, the base62 of 32 random bytes and the key row's
  id, `_`, and the base62 of their CRC32, about 78 letters. GitHub's secret scanning can find one
  with `\\bmhub_[0-9A-Za-z]{60,70}_[0-9A-Za-z]{1,6}\\b`.

  What is left here is what the hub's own code needs of a key: its lead, the first letters a page
  shows (`prefix/1`), and whether a token is one at all (`key?/1`); the strategy checks the rest,
  the checksum first, before anything is read.
  """

  @lead "mhub_"
  @shown 12

  @doc "What every key starts with: `#{@lead}`."
  @spec lead() :: String.t()
  def lead, do: @lead

  @doc "The first #{@shown} letters of `key`, to tell keys apart on a page."
  @spec prefix(String.t()) :: String.t()
  def prefix(key) when is_binary(key), do: String.slice(key, 0, @shown)

  @doc "Whether `text` is meant as a key: it starts with `#{@lead}`. The strategy checks the rest."
  @spec key?(term()) :: boolean()
  def key?(@lead <> _rest), do: true
  def key?(_text), do: false
end
