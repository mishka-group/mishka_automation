# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Auth do
  @moduledoc """
  The key and the address of one call to a model provider: the one place the model call
  (`MishkaAutomation.AI.Call`), Knowledge's embedder and its reranker open a site's key and check
  where it goes.

    * `key/2` opens the secret of the site's connection `name` for this one call
      (`MishkaAutomation.Resources.Actions.Sign.for_model/2`, one read). The caller hands it to
      ReqLLM as `api_key:` and keeps it nowhere: no row, no line, no telemetry, no answer. A key
      is only ever looked up on the site it is asked for, so a key of one site never signs a call
      of another.
    * `address/1` checks an address the way a step's is checked (`MishkaAutomation.StepType.Net`):
      http(s), and never inside this network unless the host allows private hosts
      (`config :mishka_automation, allow_private_hosts: true`), or the address's host is one the
      host names (`config :mishka_automation, MishkaAutomation.AI.Auth, private_hosts: ["localhost"]`,
      plain http allowed, as the suite's stand-in needs).
    * `connection/2` is both for a caller whose address is its connection's own (Knowledge): the
      key and, when the connection has an address, `base_url:` checked.

  Every answer is a keyword list for ReqLLM, or `{:error, sentence}`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net

  @doc """
  The secret of the connection `name` of `site_id`: `{:ok, secret, connection}`, or
  `{:error, sentence}` when it is missing, paused, ended or unreadable.
  """
  @spec key(String.t(), String.t()) :: {:ok, String.t(), map()} | {:error, String.t()}
  def key(site_id, name) when is_binary(site_id) and is_binary(name) do
    case Sign.for_model(site_id, name) do
      {:ok, %{connection: connection, secret: secret}} -> {:ok, secret, connection}
      {:error, _why, sentence} -> {:error, sentence}
    end
  end

  @doc """
  `[base_url: url]` when `url` is an address a call may go to (see the moduledoc), `[]` for none,
  or `{:error, sentence}`.
  """
  @spec address(String.t() | nil) :: {:ok, keyword()} | {:error, String.t()}
  def address(url) when is_binary(url) and url != "" do
    case named_private?(url) do
      true -> {:ok, [base_url: url]}
      false -> with :ok <- Net.check_address(url), do: {:ok, [base_url: url]}
    end
  end

  def address(_url), do: {:ok, []}

  @doc """
  The ReqLLM options of a call signed with the connection `name` of `site_id`: its key, and its
  address when it has one. `{:error, sentence}` when the connection cannot be used or its address
  may not be reached.
  """
  @spec connection(String.t(), String.t()) :: {:ok, keyword()} | {:error, String.t()}
  def connection(site_id, name) do
    with {:ok, secret, connection} <- key(site_id, name),
         {:ok, base} <- address(connection.base_url) do
      {:ok, [api_key: secret] ++ base}
    end
  end

  @doc "The hosts the host lets a model call reach inside the network (none unless set)."
  @spec private_hosts() :: [String.t()]
  def private_hosts,
    do:
      :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(:private_hosts, [])

  defp named_private?(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host}} when scheme in ["http", "https"] ->
        host in private_hosts()

      _not_web ->
        false
    end
  end
end
