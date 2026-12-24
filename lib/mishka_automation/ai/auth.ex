# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Auth do
  @moduledoc """
  The key and the address of one call to a model provider: the one place the model call
  (`MishkaAutomation.AI.Call`) and Knowledge's embedder and reranker
  (`MishkaAutomation.AI.OnProvider`) open a site's key and check where it goes.

    * `key/3` opens the secret of the site's connection `name` for this one call
      (`MishkaAutomation.Resources.Actions.Sign.for_model/3`, one read), and only when the call
      goes to the connection's own host: a provider whose address was changed since its key was
      typed gets no key until it is typed again. The caller hands it to
      ReqLLM as `api_key:` and keeps it nowhere: no row, no line, no telemetry, no answer. A key
      is only ever looked up on the site it is asked for, so a key of one site never signs a call
      of another.
    * `address/1` checks an address the way a step's is checked (`MishkaAutomation.StepType.Net`):
      http(s), and never inside this network unless the host allows private hosts
      (`config :mishka_automation, allow_private_hosts: true`), or the address's host is one the
      host names (`config :mishka_automation, MishkaAutomation.AI.Auth, private_hosts: ["localhost"]`,
      plain http allowed, as the suite's stand-in needs). One inside the network that the host
      does not name is refused with a sentence that says what to add to that config. It answers
      the IP address the check passed (`:address`) beside `:base_url`; a host the host names is
      not looked up here.
    * `options/2` and `stream_options/2` are the ReqLLM options that send the call to that IP
      address, so a name that answers another one a moment later is not asked again; TLS, the
      certificate's check and `Host` keep the name (`MishkaAutomation.StepType.Net.Pinned`). An
      answer goes through Req and a stream through Finch, each on a connection of its own. With
      no address the library's own is used, a name written in its code.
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
  inside a report, a format's arguments or the event's metadata (a `crash_reason` and its
  stacktrace's arguments) is cut where it is; an event is copied only when it holds a key.

  The table belongs to a small process started by the first call under
  `MishkaAutomation.Engine.Instances`, which adds the filter before it makes the table. A call
  puts its row in itself and casts to the owner, so no call waits on it; the owner watches each
  caller and drops its rows when it dies, and the call drops its own when it answers, raises or
  throws. The table's heir is `MishkaAutomation.AI.Auth.Heir`, a process of the extension's own
  supervision tree that does nothing else: a killed owner leaves the table, with every key in
  flight still cut, to the heir, which gives it to the owner the next call starts; a killed heir
  leaves it with the owner. `:logger` drops a filter that raised once; this one never raises (an
  event it cannot read while a key is in flight, or one read while the table goes, is dropped),
  and every call adds it again if it is missing.

  No Mishka code attaches to Finch's telemetry (`[:finch, …]`), whose events carry the request
  and so its headers and key: a host never lists one in `MishkaAutomation.Triggers.Bridges`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  use GenServer

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Said
  alias MishkaAutomation.Helpers.LogFilter
  alias MishkaAutomation.Memory.Connections
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net
  alias MishkaAutomation.StepType.Net.Pinned

  @held __MODULE__
  @callers [{{:"$1", :_, :_}, [], [:"$1"]}]
  @patterns [{{:_, :_, :"$1"}, [], [:"$1"]}]
  @provider_apps [:req_llm, :finch, :req, :mint]
  @crash_levels [:error, :critical, :alert, :emergency]

  @doc """
  The secret of the connection `name` of `site_id`: `{:ok, secret, connection}`, or
  `{:error, sentence}` when it is missing, paused, ended or unreadable, or when `url`, the address
  the call goes to, is not on the connection's own host.
  """
  @spec key(String.t(), String.t(), String.t() | nil) ::
          {:ok, String.t(), map()} | {:error, String.t()}
  def key(site_id, name, url \\ nil) when is_binary(site_id) and is_binary(name) do
    case Sign.for_model(site_id, name, url, private_hosts()) do
      {:ok, %{connection: connection, secret: secret}} -> {:ok, secret, connection}
      {:error, _why, sentence} -> {:error, sentence}
    end
  end

  @doc "`key/3` for a call, with an empty secret and no connection for a call that names no key."
  @spec secret(String.t(), String.t() | nil, String.t() | nil) ::
          {:ok, String.t(), struct() | nil} | {:error, String.t()}
  def secret(_site_id, nil, _url), do: {:ok, "", nil}
  def secret(site_id, name, url), do: key(site_id, name, url)

  @doc """
  Writes a key's "Last used" once a call ends, at most once a minute; nothing for no key. A key the
  provider refused reads refused until a call with it is answered: a call that failed any other
  way (a limit, no answer) says nothing about the key.
  """
  @spec noted(struct() | nil, term()) :: :ok
  def noted(nil, _result), do: :ok

  def noted(connection, result),
    do: Connections.noted(connection, refused?(result))

  defp refused?({:key_refused, _sentence}), do: true
  defp refused?({:ok, _answer}), do: false
  defp refused?(_failed), do: nil

  @doc """
  `[base_url: url, address: ip]` when `url` is an address a call may go to (see the moduledoc),
  with no `address` for a host the host names, `[]` for no `url`, or `{:error, sentence}`. Handed
  to `options/2` or `stream_options/2`.
  """
  @spec address(String.t() | nil) :: {:ok, keyword()} | {:error, String.t()}
  def address(url) when is_binary(url) and url != "" do
    case named_private?(url) do
      true ->
        {:ok, [base_url: url]}

      false ->
        with {:ok, ip} <- Net.checked_address(url, inside(url)),
             do: {:ok, [base_url: url, address: ip]}
    end
  end

  def address(_url), do: {:ok, []}

  # What the host must allow, and where, so the person can hand it to whoever runs the server.
  defp inside(url) do
    %URI{host: host} = URI.parse(url)

    plain(
      "default",
      gettext_noop(
        "The address points inside this network, and this server does not allow it. Whoever runs the server allows it by adding \"{$host}\" to private_hosts of MishkaAutomation.AI.Auth in its config, and starting it again."
      ),
      host: host || url
    )
  end

  @doc """
  The ReqLLM options of a call to `base` (`address/1`) that is answered whole,
  with the Req options `http`: `base` without its `address`, and `req_http_options:` that connect
  to it. A redirect is not followed: what signs the call is for the address that was checked.
  """
  @spec options(keyword(), keyword()) :: keyword()
  def options(base, http) do
    http = Keyword.put(http, :redirect, false)

    case Keyword.pop(base, :address) do
      {nil, base} -> base ++ [req_http_options: http]
      {address, base} -> base ++ [req_http_options: Pinned.options(http, address)]
    end
  end

  @doc "`options/2` for a stream, which ReqLLM sends through its own Finch instance."
  @spec stream_options(keyword(), keyword()) :: keyword()
  def stream_options(base, http) do
    case Keyword.pop(base, :address) do
      {nil, base} ->
        base ++ [req_http_options: http]

      {address, base} ->
        finch = ReqLLM.Application.finch_name()
        {connect, http} = Keyword.pop(http, :connect_options, [])

        base ++
          [
            req_http_options: http,
            on_finch_request: &Pinned.finch(&1, finch, address, connect)
          ]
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

  # The filter is in place before the table can hold a key. A new table names `Heir` its heir; a
  # table the heir kept is asked back, so this owner owns it, and each caller with a key in it is
  # watched again.
  @impl GenServer
  def init(nil) do
    :ok = filtered()
    :ok = @held |> :ets.whereis() |> owned()
    {:ok, @held |> :ets.select(@callers) |> Enum.uniq() |> Enum.reduce(%{}, &watched/2)}
  end

  @impl GenServer
  def handle_cast({:watch, caller}, watching), do: {:noreply, watched(caller, watching)}

  def handle_cast({:heir, heir}, watching) do
    :ok = @held |> :ets.info(:owner) |> heir_set(heir)
    {:noreply, watching}
  end

  @impl GenServer
  def handle_info({:DOWN, _ref, :process, caller, _why}, watching) do
    true = :ets.delete(@held, caller)
    {:noreply, Map.delete(watching, caller)}
  end

  def handle_info(_other, watching), do: {:noreply, watching}

  defp watched(caller, watching) when is_map_key(watching, caller), do: watching
  defp watched(caller, watching), do: Map.put(watching, caller, Process.monitor(caller))

  defp owned(:undefined) do
    _table =
      :ets.new(@held, [
        :named_table,
        :public,
        :duplicate_bag,
        __MODULE__.Heir |> Process.whereis() |> heir(),
        read_concurrency: true,
        write_concurrency: true
      ])

    :ok
  end

  defp owned(_kept), do: __MODULE__.Heir.back(self())

  # A restarted heir is named the table's heir again, so the owner killed next leaves the table.
  defp heir_set(owner, heir) when owner == self() do
    true = :ets.setopts(@held, heir(heir))
    :ok
  end

  defp heir_set(_owner, _heir), do: :ok

  defp heir(heir) when is_pid(heir), do: {:heir, heir, nil}
  defp heir(nil), do: {:heir, :none}

  @doc """
  `unlogged/2` with the time `fun` took: `{milliseconds, answer}`, for what a failure says of it
  (`waited` of `MishkaAutomation.AI.Said.heard/2`).
  """
  @spec timed(String.t() | nil, (-> result)) :: {non_neg_integer(), result} when result: term()
  def timed(secret, fun), do: :timer.tc(fn -> unlogged(secret, fun) end, :millisecond)

  @doc """
  Runs `fun` (one call to a provider, signed with `secret`) and answers what it answers, with
  `secret` cut out of every log line of ReqLLM, Finch, Req and Mint, and every crash report,
  written while it runs, by any process (see the moduledoc). An empty secret has nothing to cut.
  The key leaves the table when `fun` answers, raises or throws, and when its process dies. What
  `fun` raises, throws or exits with goes on with the key cut from it and from its stacktrace.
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
    catch
      kind, reason -> cut_raise(kind, reason, __STACKTRACE__, [elem(held, 2)])
    after
      forget(held)
    end
  end

  # What the call raised is logged by its job once the key has left the table, so the key is cut
  # from the exception and from its stacktrace's arguments before they go on.
  defp cut_raise(kind, reason, stacktrace, patterns),
    do: :erlang.raise(kind, cut_term(reason, patterns), cut_term(stacktrace, patterns))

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
      _held -> cut(event, table)
    end
  end

  # The table is read inside the `catch`: a table gone since `held/2` saw a key in it, like any
  # event it cannot read, drops the event. Its message and its metadata (a `crash_reason`, a
  # stacktrace's arguments) are cut, and the event is copied only when one held a key.
  defp cut(event, table) do
    patterns = :ets.select(table, @patterns)
    %{msg: msg, meta: meta} = event

    case {cut_message(msg, patterns), cut_term(meta, patterns)} do
      {^msg, ^meta} -> event
      {cut_msg, cut_meta} -> %{event | msg: cut_msg, meta: cut_meta}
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

  # Every binary inside a term (a report, a format's arguments, the metadata) cut, its shape kept;
  # a term with no key in it is answered as it is, never copied.
  defp cut_term(term, patterns) do
    case holds?(term, patterns) do
      true -> cut_all(term, patterns)
      false -> term
    end
  end

  defp holds?(binary, patterns) when is_binary(binary),
    do: Enum.any?(patterns, &(:binary.match(binary, &1) != :nomatch))

  defp holds?([head | tail], patterns), do: holds?(head, patterns) or holds?(tail, patterns)

  defp holds?(tuple, patterns) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> holds?(patterns)

  defp holds?(map, patterns) when is_map(map), do: map |> :maps.values() |> holds?(patterns)
  defp holds?(_other, _patterns), do: false

  defp cut_all(binary, patterns) when is_binary(binary), do: cut_text(binary, patterns)

  defp cut_all([head | tail], patterns),
    do: [cut_all(head, patterns) | cut_all(tail, patterns)]

  defp cut_all(tuple, patterns) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> cut_all(patterns) |> List.to_tuple()

  defp cut_all(map, patterns) when is_map(map),
    do: :maps.map(fn _key, value -> cut_all(value, patterns) end, map)

  defp cut_all(other, _patterns), do: other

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

  defp filtered, do: LogFilter.ensure(__MODULE__, {&__MODULE__.log_filter/2, @held})
end

defmodule MishkaAutomation.AI.Auth.Heir do
  @moduledoc """
  The heir of the key table of `MishkaAutomation.AI.Auth`: a process that does nothing else, so
  it outlives every owner. It starts first in the extension's supervision tree, before anything
  can make a call (`MishkaAutomation.Plugins.ai_children/0`).

  When the owner dies, the table passes to the heir with every key in flight, so the log filter
  keeps cutting them; the next owner asks for it back (`back/1`) and gets it. When the heir dies,
  the owner keeps the table, and the heir its supervisor starts again names itself the table's
  heir (`{:heir, pid}` cast to the owner).
  """

  use GenServer

  @held MishkaAutomation.AI.Auth

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Gives the table to `owner` when the heir holds it, and answers `:ok` once it is given, or when
  the heir holds none or is down.
  """
  @spec back(pid()) :: :ok
  def back(owner) when is_pid(owner) do
    _answer =
      __MODULE__
      |> :gen_server.send_request({:back, owner})
      |> :gen_server.receive_response(5_000)

    :ok
  end

  @impl GenServer
  def init(nil) do
    :ok = GenServer.cast(@held, {:heir, self()})
    {:ok, nil}
  end

  @impl GenServer
  def handle_call({:back, owner}, _from, nil) do
    :ok = handed(owner)
    {:reply, :ok, nil}
  end

  # The table of a killed owner: given at once to the owner already started, if one is.
  @impl GenServer
  def handle_info({:"ETS-TRANSFER", @held, _from, _data}, nil) do
    :ok = @held |> Process.whereis() |> handed()
    {:noreply, nil}
  end

  def handle_info(_other, nil), do: {:noreply, nil}

  defp handed(owner) when is_pid(owner) and owner != self() do
    case :ets.info(@held, :owner) == self() and Process.alive?(owner) do
      true ->
        true = :ets.give_away(@held, owner, nil)
        :ok

      false ->
        :ok
    end
  end

  defp handed(_none), do: :ok
end
