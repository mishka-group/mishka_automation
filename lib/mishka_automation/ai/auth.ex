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
    * `unlogged/2` sends a call with its key kept out of every provider log line (below).

  Every answer is a keyword list for ReqLLM, or `{:error, sentence}`.

  ## No key in a log line

  A provider may repeat the key in its error answer, and ReqLLM logs a failed stream's answer
  whole ("Streaming provider/API request failed: … response_body: …") from its own process, with
  no option to leave the body out. So the key of a call in flight is held in a table of this node
  for as long as `unlogged/2` runs, and a primary `:logger` filter (`log_filter/2`) cuts every key
  it holds, as it is and URL-encoded (`MishkaAutomation.AI.Said.forms/1`, compiled once when the
  key is put in), out of every log event of ReqLLM, Finch, Req and Mint, in whichever process
  logs it. Those are read by the `application` metadata their `Logger` calls carry; a crash
  report (an error of the `[:otp | _]` domain, which may hold a process's state) is cut too.
  Every other event is passed on at once, with no table read, so an SQL line costs the filter a
  map match whatever is in flight. A message keeps its shape: text stays text, and every binary
  inside a report or a format's arguments is cut where it is.

  The table belongs to a small process started by the first call under
  `MishkaAutomation.Engine.Instances`, which adds the filter before it makes the table. A call
  puts its row in itself and casts to the owner, so no call waits on it; the owner watches each
  caller and drops its rows when it dies, and the call drops its own when it answers, raises or
  throws. The supervisor is the table's heir, so a killed owner leaves the table, and the owner
  the next call starts watches every caller in it. `:logger` drops a filter that raised once;
  this one never raises (an event it cannot read while a key is in flight is dropped), and every
  call adds it again if it is missing.

  No Mishka code attaches to Finch's telemetry (`[:finch, …]`), whose events carry the request
  and so its headers and key: a host never lists one in `MishkaAutomation.Triggers.Bridges`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  use GenServer

  alias MishkaAutomation.AI.Said
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net

  @held __MODULE__
  @callers [{{:"$1", :_, :_}, [], [:"$1"]}]
  @patterns [{{:_, :_, :"$1"}, [], [:"$1"]}]
  @provider_apps [:req_llm, :finch, :req, :mint]
  @crash_levels [:error, :critical, :alert, :emergency]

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

  # Temporary: the next call starts it again, so an owner that keeps failing never uses up the
  # restarts of the supervisor every workflow instance runs under.
  @doc false
  def child_spec(opts),
    do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, restart: :temporary}

  # The filter is in place before the table can hold a key. A table that outlived its owner (held
  # by the heir) is kept, and each caller with a key in it is watched again.
  @impl GenServer
  def init(nil) do
    :ok = filtered()

    if :ets.whereis(@held) == :undefined do
      :ets.new(@held, [
        :named_table,
        :public,
        :duplicate_bag,
        heir(),
        read_concurrency: true,
        write_concurrency: true
      ])
    end

    {:ok, @held |> :ets.select(@callers) |> Enum.uniq() |> Enum.reduce(%{}, &watched/2)}
  end

  @impl GenServer
  def handle_cast({:watch, caller}, watching), do: {:noreply, watched(caller, watching)}

  @impl GenServer
  def handle_info({:DOWN, _ref, :process, caller, _why}, watching) do
    true = :ets.delete(@held, caller)
    {:noreply, Map.delete(watching, caller)}
  end

  def handle_info(_other, watching), do: {:noreply, watching}

  defp watched(caller, watching) when is_map_key(watching, caller), do: watching
  defp watched(caller, watching), do: Map.put(watching, caller, Process.monitor(caller))

  # The supervisor the owner runs under keeps the table if the owner is killed.
  defp heir do
    case Process.get(:"$ancestors") do
      [parent | _above] when is_atom(parent) -> parent |> Process.whereis() |> heir()
      [parent | _above] -> heir(parent)
      _none -> heir(nil)
    end
  end

  defp heir(parent) when is_pid(parent), do: {:heir, parent, nil}
  defp heir(_none), do: {:heir, :none}

  @doc """
  Runs `fun` (one call to a provider, signed with `secret`) and answers what it answers, with
  `secret` cut out of every log line of ReqLLM, Finch, Req and Mint, and every crash report,
  written while it runs, by any process (see the moduledoc). An empty secret has nothing to cut.
  The key leaves the table when `fun` answers, raises or throws, and when its process dies.
  """
  @spec unlogged(String.t() | nil, (-> result)) :: result when result: term()
  def unlogged(secret, fun) when secret in [nil, ""] and is_function(fun, 0), do: fun.()

  def unlogged(secret, fun) when is_binary(secret) and is_function(fun, 0) do
    :ok = ensure()
    held = {self(), make_ref(), Said.pattern(secret)}

    # Watched first: a caller killed before its insert leaves nothing; one killed after it is seen.
    :ok = GenServer.cast(__MODULE__, {:watch, self()})
    true = :ets.insert(@held, held)

    try do
      fun.()
    after
      forget(held)
    end
  end

  defp forget(held) do
    if :ets.whereis(@held) != :undefined, do: :ets.delete_object(@held, held)
  end

  @doc """
  The primary `:logger` filter `unlogged/2` relies on. An event of any other code is passed on at
  once, with no table read. An event of ReqLLM, Finch, Req or Mint (its `application` metadata),
  or a crash report (an error of the `[:otp | _]` domain), has every key in flight cut out of its
  message, which keeps its shape; a plain-text one with a key becomes valid UTF-8. Never raises:
  an event it cannot read while a key is in flight is dropped.
  """
  @spec log_filter(:logger.log_event(), atom()) :: :logger.filter_return()
  def log_filter(%{meta: %{application: app}} = event, table) when app in @provider_apps,
    do: held(event, table)

  def log_filter(%{level: level, meta: %{domain: [:otp | _domain]}} = event, table)
      when level in @crash_levels,
      do: held(event, table)

  def log_filter(event, _table), do: event

  defp held(event, table) do
    case :ets.info(table, :size) do
      size when size in [0, :undefined] -> event
      _held -> cut(event, :ets.select(table, @patterns))
    end
  end

  defp cut(%{msg: msg} = event, patterns) do
    case cut_message(msg, patterns) do
      ^msg -> event
      cut -> %{event | msg: cut}
    end
  catch
    _kind, _reason -> :stop
  end

  defp cut_message({:string, chardata}, patterns) do
    text = text(chardata)

    case cut_text(text, patterns) do
      ^text -> {:string, chardata}
      cut -> {:string, String.replace_invalid(cut)}
    end
  end

  defp cut_message({:report, report}, patterns), do: {:report, cut_term(report, patterns)}
  defp cut_message(msg, patterns), do: cut_term(msg, patterns)

  # Every binary inside a term (a report, a format's arguments) cut, its shape kept.
  defp cut_term(binary, patterns) when is_binary(binary), do: cut_text(binary, patterns)

  defp cut_term([head | tail], patterns),
    do: [cut_term(head, patterns) | cut_term(tail, patterns)]

  defp cut_term(tuple, patterns) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> cut_term(patterns) |> List.to_tuple()

  defp cut_term(map, patterns) when is_map(map),
    do: :maps.map(fn _key, value -> cut_term(value, patterns) end, map)

  defp cut_term(other, _patterns), do: other

  defp cut_text(text, patterns), do: Enum.reduce(patterns, text, &Said.cut_compiled(&2, &1))

  # Chardata as bytes, whatever it holds: a binary as it is (valid UTF-8 or not), a code point in
  # UTF-8, and anything else as it inspects.
  defp text(binary) when is_binary(binary), do: binary
  defp text(chardata), do: chardata |> bytes() |> IO.iodata_to_binary()

  defp bytes([head | tail]), do: [bytes(head) | bytes(tail)]
  defp bytes([]), do: []
  defp bytes(binary) when is_binary(binary), do: binary

  defp bytes(char) when char in 0..0xD7FF or char in 0xE000..0x10FFFF,
    do: <<char::utf8>>

  defp bytes(other), do: inspect(other)

  # The owner is up (its `init/1` made the table) and the filter in place: `:logger` drops a
  # filter that raised once, so it is added again whenever it is missing.
  defp ensure do
    with :ok <- owner(), do: filtered()
  end

  defp owner do
    case {Process.whereis(__MODULE__), :ets.whereis(@held)} do
      {nil, _table} ->
        started(DynamicSupervisor.start_child(MishkaAutomation.Engine.Instances, __MODULE__))

      {pid, :undefined} ->
        waited(pid)

      _up ->
        :ok
    end
  end

  defp started({:ok, _pid}), do: :ok
  defp started({:error, {:already_started, pid}}), do: waited(pid)

  # The name is taken before `init/1` made the table: waiting on the process's state waits for it.
  defp waited(pid) do
    _state = :sys.get_state(pid)
    :ok
  end

  defp filtered do
    with %{filters: filters} <- :logger.get_primary_config(),
         false <- List.keymember?(filters, __MODULE__, 0) do
      added(:logger.add_primary_filter(__MODULE__, {&__MODULE__.log_filter/2, @held}))
    else
      _in_place -> :ok
    end
  end

  defp added(:ok), do: :ok
  defp added({:error, {:already_exist, __MODULE__}}), do: :ok
end
