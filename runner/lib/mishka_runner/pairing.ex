# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Pairing do
  @moduledoc """
  The site this machine belongs to and what proves it there: the machine's own key, and the public
  key every piece of work is signed for (`MishkaRunner.Envelope`). It is written once, when the
  machine is paired, and never shown: `inspect/1` leaves the key out.
  """

  alias MishkaRunner.Home

  @enforce_keys [:site, :machine, :name, :key, :public_key]
  @derive {Inspect, except: [:key]}
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          site: String.t(),
          machine: String.t(),
          name: String.t(),
          key: String.t(),
          public_key: binary()
        }

  @doc "The address of `typed` when a key may be sent there: HTTPS, or this machine itself."
  @spec site(String.t()) :: {:ok, String.t()} | :error
  def site(typed) do
    uri = URI.parse(typed)

    if is_binary(uri.host) and uri.host != "" and is_nil(uri.userinfo) and safe?(uri),
      do: {:ok, URI.to_string(%URI{scheme: uri.scheme, host: uri.host, port: uri.port})},
      else: :error
  end

  defp safe?(%{scheme: "https"}), do: true

  defp safe?(%{scheme: "http", host: host}),
    do: host in ["localhost", "127.0.0.1", "::1"] or String.ends_with?(host, ".localhost")

  defp safe?(_uri), do: false

  @doc "The pairing of what `site` answered to a code, or `:error` when it is not one."
  @spec of_answer(String.t(), map()) :: {:ok, t()} | :error
  def of_answer(site, %{"machine" => machine, "key" => key, "public_key" => public} = answer)
      when is_binary(machine) and is_binary(key) and is_binary(public) do
    case Base.decode64(public) do
      {:ok, <<_::256>> = public_key} ->
        {:ok,
         %__MODULE__{
           site: site,
           machine: machine,
           name: to_string(answer["name"] || machine),
           key: key,
           public_key: public_key
         }}

      _not_a_key ->
        :error
    end
  end

  def of_answer(_site, _other), do: :error

  @doc "Keeps `pairing` in the folder `home`."
  @spec keep(t(), String.t()) :: :ok
  def keep(pairing, home) do
    pairing
    |> Map.from_struct()
    |> Map.update!(:public_key, &Base.encode64/1)
    |> then(&Home.write!(file(home), &1))
  end

  @doc "The pairing kept in `home`."
  @spec read(String.t()) :: {:ok, t()} | :none | {:error, :open_to_others}
  def read(home) do
    with {:ok, %{"site" => site} = kept} <- Home.read(file(home)),
         {:ok, pairing} <- of_answer(site, kept) do
      {:ok, pairing}
    else
      {:error, :open_to_others} = refused -> refused
      _none -> :none
    end
  end

  @doc "Removes it from `home`."
  @spec forget(String.t()) :: :ok
  def forget(home) do
    File.rm(file(home))
    :ok
  end

  defp file(home), do: Path.join(home, "pairing")
end
