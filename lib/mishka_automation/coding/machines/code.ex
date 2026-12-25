# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Code do
  @moduledoc """
  The pairing code of a machine and the key of a runner: how they are made, and the hashes that are
  all the site keeps of them.

  A code is six letters and digits, such as `7K2-94Q`, with none that read alike, and is good for
  #{10} minutes. It is too short to be hashed alone, so `hash/2` keys it with the endpoint's
  `secret_key_base` and the site: a copy of the database cannot be searched for it, and one site's
  code is nothing on another. A runner's key is 32 random bytes and starts with `#{"mrun_"}`.
  """

  @letters ~c"23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
  @minutes 10
  @lead "mrun_"

  @doc "How many minutes a code works."
  @spec minutes() :: pos_integer()
  def minutes, do: @minutes

  @doc "What every runner's key starts with."
  @spec lead() :: String.t()
  def lead, do: @lead

  @doc "A new code, as it is shown and typed."
  @spec new() :: String.t()
  def new do
    <<first::binary-size(3), last::binary>> =
      for <<byte <- :crypto.strong_rand_bytes(6)>>,
        into: "",
        do: <<Enum.at(@letters, rem(byte, 32))>>

    first <> "-" <> last
  end

  @doc "The hash of `code` on `site_id`; small letters, spaces and a missing dash are the same code."
  @spec hash(String.t(), String.t()) :: String.t()
  def hash(code, site_id) do
    typed = code |> String.upcase() |> String.replace(~r/[^0-9A-Z]/, "")
    "coding pairing code" |> secret(site_id) |> mac(typed)
  end

  @doc "A new key of a runner."
  @spec key() :: String.t()
  def key, do: @lead <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  @doc "The hash a runner's key is kept and found by."
  @spec key_hash(String.t()) :: String.t()
  def key_hash(key), do: :sha256 |> :crypto.hash(key) |> Base.encode16(case: :lower)

  @doc """
  The key pair (Ed25519) the site signs the work of one machine with, made again from the
  endpoint's `secret_key_base` and the hash of the machine's own key: nothing is kept, no two
  machines share a pair, and a new key of the machine is a new pair.
  """
  @spec signing_pair(String.t()) :: {public :: binary(), private :: binary()}
  def signing_pair(key_hash) do
    seed = "coding envelope" |> secret(key_hash) |> then(&:crypto.hash(:sha256, &1))
    :crypto.generate_key(:eddsa, :ed25519, seed)
  end

  @doc "The signature of `named`, a task and its attempt, for the machine whose key has the hash `key_hash`."
  @spec sign(String.t(), binary()) :: binary()
  def sign(key_hash, named),
    do: :crypto.mac(:hmac, :sha256, secret("coding task token", key_hash), named)

  @doc "Whether `signed` is what `sign/2` makes of `named`."
  @spec signed?(String.t(), binary(), binary()) :: boolean()
  def signed?(key_hash, named, signed),
    do: Plug.Crypto.secure_compare(sign(key_hash, named), signed)

  defp secret(purpose, scope) do
    endpoint = Application.get_env(:mishka_cms_core, :endpoint)
    :crypto.mac(:hmac, :sha256, endpoint.config(:secret_key_base), purpose <> ":" <> scope)
  end

  defp mac(key, text), do: :hmac |> :crypto.mac(:sha256, key, text) |> Base.encode16(case: :lower)
end
