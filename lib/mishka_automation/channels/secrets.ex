# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Secrets do
  @moduledoc """
  The secrets of a chat account (`MishkaAutomation.ChannelAccount`): the typed ones and the ones the
  site makes, sealed together as one text with the core's `MishkaCmsCore.Settings.seal/2`. They are
  opened for one call of the platform (`MishkaAutomation.Channels.Accounts.value/3`) and never kept
  open, logged or handed to a job.
  """

  @salt "mishka automation channel account"
  @handle "mishka automation channel handle"

  @doc "A new secret the site makes: 32 random bytes, URL-safe."
  @spec new() :: String.t()
  def new, do: 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  @doc "`secrets`, by name, sealed as one text."
  @spec seal(%{optional(atom()) => String.t()}) :: String.t()
  def seal(secrets), do: secrets |> JSON.encode!() |> MishkaCmsCore.Settings.seal(@salt)

  @doc """
  The secrets named `names` of what `seal/1` made; none when nothing is sealed, or when the server's
  key changed since.
  """
  @spec open(String.t() | nil, [atom()]) :: %{optional(atom()) => String.t()}
  def open(sealed, names) do
    case MishkaCmsCore.Settings.open(sealed, @salt) do
      nil -> %{}
      text -> text |> JSON.decode!() |> named(names)
    end
  end

  defp named(secrets, names) do
    for name <- names, secret = secrets[to_string(name)], into: %{}, do: {name, secret}
  end

  @doc "The short-lived handle of an event, sealed for its row; nil for none."
  @spec seal_handle(String.t() | nil) :: String.t() | nil
  def seal_handle(handle), do: MishkaCmsCore.Settings.seal(handle, @handle)

  @doc "What `seal_handle/1` sealed, opened."
  @spec open_handle(String.t() | nil) :: String.t() | nil
  def open_handle(sealed), do: MishkaCmsCore.Settings.open(sealed, @handle)

  @doc """
  The ends of `value`, which a page shows in its place: four characters and two. A value of fewer
  than twelve characters shows none of it.
  """
  @spec hint(String.t()) :: String.t()
  def hint(value) do
    case String.length(value) do
      long when long >= 12 ->
        String.slice(value, 0, 4) <> "••••••••" <> String.slice(value, -2, 2)

      _short ->
        "••••••••"
    end
  end
end
