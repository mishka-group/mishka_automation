# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Key do
  @moduledoc """
  The MCP hub's access keys (#172): `mhub_` and 32 random bytes in URL-safe base64, 48 letters in
  all. A row keeps only `digest/1` (SHA-256, in hex) and `prefix/1` (the first 12 letters), so a
  stolen row rebuilds no key, and a key is found by its digest in one indexed read.
  """

  @lead "mhub_"
  @bytes 32
  @shown 12

  @doc "A new key."
  @spec new() :: String.t()
  def new, do: @lead <> Base.url_encode64(:crypto.strong_rand_bytes(@bytes), padding: false)

  @doc "The SHA-256 digest of `key`, in lower-case hex."
  @spec digest(String.t()) :: String.t()
  def digest(key) when is_binary(key),
    do: :sha256 |> :crypto.hash(key) |> Base.encode16(case: :lower)

  @doc "The first #{@shown} letters of `key`, to tell keys apart on a page."
  @spec prefix(String.t()) :: String.t()
  def prefix(key) when is_binary(key), do: String.slice(key, 0, @shown)

  @doc "Whether `text` has the shape of a key: `mhub_` and 43 URL-safe base64 letters."
  @spec key?(term()) :: boolean()
  def key?(@lead <> rest) when byte_size(rest) == 43,
    do: String.match?(rest, ~r/\A[A-Za-z0-9_-]+\z/)

  def key?(_text), do: false
end
