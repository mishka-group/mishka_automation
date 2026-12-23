# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Proof do
  @moduledoc """
  The ways a chat platform proves that a request is its own, for
  `c:MishkaAutomation.Channels.Platform.verify/2`. Each answers `:ok` or `{:error, reason}`:
  `:unsigned` when the proof is missing or cannot be read, `:wrong` when it does not match, `:old`
  when it was made too long ago to be anything but a replay.

  Every comparison takes the same time whatever is given, and a missing or empty secret matches
  nothing.

      def verify(request, %{secrets: %{signing: secret}}) do
        time = request.headers["x-chat-time"]

        with :ok <- Proof.fresh(time, request.at),
             do: Proof.hmac(request.headers["x-chat-signature"], secret, [time, ":", request.body])
      end
  """

  @typedoc "Why a request is not believed."
  @type refusal :: :unsigned | :wrong | :old

  @window 300

  @doc "`given`, a secret the platform sends back in a header, is `secret`."
  @spec secret(String.t() | nil, String.t() | nil) :: :ok | {:error, refusal()}
  def secret(given, _secret) when given in [nil, ""], do: {:error, :unsigned}
  def secret(_given, secret) when secret in [nil, ""], do: {:error, :wrong}
  def secret(given, secret), do: given |> Plug.Crypto.secure_compare(secret) |> said()

  @doc """
  `given`, in hex, is the HMAC-SHA256 of `signed` with `secret`. Take off what a platform writes
  before the hex (`"v0="`) first.
  """
  @spec hmac(String.t() | nil, String.t() | nil, iodata()) :: :ok | {:error, refusal()}
  def hmac(given, _secret, _signed) when given in [nil, ""], do: {:error, :unsigned}
  def hmac(_given, secret, _signed) when secret in [nil, ""], do: {:error, :wrong}

  def hmac(given, secret, signed) do
    :hmac
    |> :crypto.mac(:sha256, secret, signed)
    |> Base.encode16(case: :lower)
    |> Plug.Crypto.secure_compare(String.downcase(given))
    |> said()
  end

  @doc "`given`, in hex, is the Ed25519 signature of `signed` by the owner of `public_key`, in hex."
  @spec ed25519(String.t() | nil, String.t() | nil, iodata()) :: :ok | {:error, refusal()}
  def ed25519(given, _public_key, _signed) when given in [nil, ""], do: {:error, :unsigned}

  def ed25519(given, public_key, signed) do
    with {:ok, <<signature::binary-size(64)>>} <- Base.decode16(given, case: :mixed),
         {:ok, <<key::binary-size(32)>>} <- Base.decode16(public_key || "", case: :mixed) do
      :eddsa |> :crypto.verify(:none, signed, signature, [key, :ed25519]) |> said()
    else
      _unreadable -> {:error, :wrong}
    end
  end

  @doc """
  `time`, in unix seconds as a header holds it, is at most `window` seconds (five minutes) from
  `at`, when the request arrived. The time counts only where the signature covers it.
  """
  @spec fresh(String.t() | nil, DateTime.t(), pos_integer()) :: :ok | {:error, refusal()}
  def fresh(time, at, window \\ @window)
  def fresh(nil, _at, _window), do: {:error, :unsigned}

  def fresh(time, at, window) do
    case Integer.parse(time) do
      {seconds, ""} -> seconds |> Kernel.-(DateTime.to_unix(at)) |> abs() |> near(window)
      _not_a_time -> {:error, :unsigned}
    end
  end

  defp near(apart, window) when apart <= window, do: :ok
  defp near(_apart, _window), do: {:error, :old}

  defp said(true), do: :ok
  defp said(false), do: {:error, :wrong}
end
