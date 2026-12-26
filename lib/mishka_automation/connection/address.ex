# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection.Address do
  @moduledoc """
  Where the secret of a connection (`MishkaAutomation.Connection`) may go: over `https`, whatever
  its kind. It is asked when a connection is saved, before its secret is opened
  (`MishkaAutomation.Resources.Actions.Sign`), and once more by `MishkaAutomation.StepType.Net` for
  every request that is signed, so a kind of another extension keeps it too.

  Plain `http` is only for the hosts whoever runs the server names

      config :mishka_automation, MishkaAutomation.Connection.Address, private_hosts: ["warehouse.internal"]

  and for the machine itself (`itself/0`) where `config :mishka_automation, allow_private_hosts: true`
  is set. A model provider at an address a person types may run on the server too: its key goes
  over `http` to the machine itself, and to the hosts named for model calls. Whether an address
  inside the network is reached at all stays `MishkaAutomation.StepType.Net`'s to say.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.Idna

  @itself ["localhost", "127.0.0.1", "::1"]

  @doc "The names of the machine the site runs on."
  @spec itself() :: [String.t()]
  def itself, do: @itself

  @doc """
  Whether a secret may be sent to `url`, or the sentence that says why not. `hosts` are more hosts
  that take it over plain http.

      iex> check("https://api.github.com/user")
      :ok
      iex> check("HTTPS://api.github.com")
      :ok
      iex> {:error, sentence} = check("http://api.github.com")
      iex> sentence
      "Only https: a secret is never sent in the clear."
      iex> check("http://localhost:11434/v1", itself())
      :ok
  """
  @spec check(String.t(), [String.t()]) :: :ok | {:error, String.t()}
  def check(url, hosts \\ []) do
    with {:ok, ascii} <- Idna.url(url),
         {:ok, %URI{scheme: scheme, host: host}} when is_binary(scheme) and is_binary(host) <-
           URI.new(ascii),
         true <- safe?(String.downcase(scheme), bare(host), hosts) do
      :ok
    else
      _in_the_clear -> {:error, gettext("Only https: a secret is never sent in the clear.")}
    end
  end

  defp safe?("https", _host, _hosts), do: true

  defp safe?("http", host, hosts),
    do: host in hosts or host in private_hosts() or (host in @itself and own_services?())

  defp safe?(_scheme, _host, _hosts), do: false

  defp bare(host),
    do: host |> String.trim_leading("[") |> String.trim_trailing("]") |> String.downcase()

  @doc """
  Whether a secret given for the address `base` may go to `url`: the same scheme, host and port,
  each host compared in its ACE form (`MishkaCmsCore.Runtime.Idna.url/1`).

      iex> same_host?("https://models.example/anthropic", "https://models.example/openai/v1")
      true
      iex> same_host?("https://models.example/v1", "https://models.example.org/v1")
      false
      iex> same_host?("https://models.example/v1", "http://models.example/v1")
      false
  """
  @spec same_host?(String.t(), String.t()) :: boolean()
  def same_host?(base, url) do
    with {:ok, base} <- Idna.url(base),
         {:ok, url} <- Idna.url(url),
         %URI{scheme: scheme, host: host, port: port} when is_binary(host) <- URI.parse(base) do
      match?(%URI{scheme: ^scheme, host: ^host, port: ^port}, URI.parse(url))
    else
      _no_address -> false
    end
  end

  @doc "The hosts whoever runs the server lets a connection reach over plain http (none unless set)."
  @spec private_hosts() :: [String.t()]
  def private_hosts,
    do:
      :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(:private_hosts, [])

  defp own_services?, do: Application.get_env(:mishka_automation, :allow_private_hosts, false)
end
