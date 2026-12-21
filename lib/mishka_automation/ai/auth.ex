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
    * `unlogged/2` sends a call with its key kept out of every log line (below).

  Every answer is a keyword list for ReqLLM, or `{:error, sentence}`.

  ## No key in a log line

  A provider may repeat the key in its error answer, and ReqLLM logs a failed stream's answer
  whole ("Streaming provider/API request failed: … response_body: …") from its own process, with
  no option to leave the body out. So the key of a call in flight is held in a table of this node
  for as long as `unlogged/2` runs, and a primary `:logger` filter (`log_filter/2`, added when the
  table is made) cuts every key it holds out of every log event's message, as it is and
  URL-encoded (`MishkaAutomation.AI.Said.cut/2`), in whichever process logs it. With no call in
  flight the filter reads one empty table and passes the event on. The table belongs to a small
  process started on the first call under `MishkaAutomation.Engine.Instances`, as
  `MishkaAutomation.AI.Limits`' does; no call waits on it.

  No Mishka code attaches to Finch's telemetry (`[:finch, …]`), whose events carry the request
  and so its headers and key: a host never lists one in `MishkaAutomation.Triggers.Bridges`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  use GenServer

  alias MishkaAutomation.AI.Said
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net

  @held __MODULE__
  @everything [{{:"$1", :_}, [], [:"$1"]}]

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

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc false
  def child_spec(opts), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}

  @impl GenServer
  def init(nil) do
    :ets.new(@held, [:named_table, :public, :bag, read_concurrency: true, write_concurrency: true])

    filtered(:logger.add_primary_filter(__MODULE__, {&__MODULE__.log_filter/2, @held}))
  end

  # A process started again finds its filter still in place, reading the new table.
  defp filtered(:ok), do: {:ok, nil}
  defp filtered({:error, {:already_exist, __MODULE__}}), do: {:ok, nil}

  @doc """
  Runs `fun` (one call to a provider, signed with `secret`) and answers what it answers, with
  `secret` cut out of every log line written while it runs, by any process (see the moduledoc).
  An empty secret has nothing to cut.
  """
  @spec unlogged(String.t() | nil, (-> result)) :: result when result: term()
  def unlogged(secret, fun) when secret in [nil, ""] and is_function(fun, 0), do: fun.()

  def unlogged(secret, fun) when is_binary(secret) and is_function(fun, 0) do
    :ok = ensure()
    held = {secret, make_ref()}
    true = :ets.insert(@held, held)
    result = fun.()
    true = :ets.delete_object(@held, held)
    result
  end

  @doc """
  The primary `:logger` filter `unlogged/2` relies on: `event` with every key in flight cut out
  of its message, which becomes plain text when it held one; `event` itself when it held none.
  """
  @spec log_filter(:logger.log_event(), atom()) :: :logger.log_event()
  def log_filter(%{msg: msg} = event, table) do
    case :ets.whereis(table) do
      :undefined -> event
      _table -> table |> :ets.select(@everything) |> Enum.uniq() |> cut(msg, event)
    end
  end

  defp cut([], _msg, event), do: event

  defp cut(secrets, msg, event) do
    text = text(msg)

    case Enum.reduce(secrets, text, &Said.cut(&2, &1)) do
      ^text -> event
      cut -> %{event | msg: {:string, cut}}
    end
  end

  defp text({:string, chardata}) do
    case :unicode.characters_to_binary(chardata) do
      text when is_binary(text) -> text
      _not_unicode -> inspect(chardata, limit: :infinity, printable_limit: :infinity)
    end
  end

  defp text(msg), do: inspect(msg, limit: :infinity, printable_limit: :infinity)

  defp ensure do
    case :ets.whereis(@held) do
      :undefined ->
        started(DynamicSupervisor.start_child(MishkaAutomation.Engine.Instances, __MODULE__))

      _table ->
        :ok
    end
  end

  defp started({:ok, _pid}), do: :ok
  # The name is taken before `init/1` made the table: waiting on the process's state waits for it.
  defp started({:error, {:already_started, pid}}) do
    _waited = :sys.get_state(pid)
    :ok
  end
end
