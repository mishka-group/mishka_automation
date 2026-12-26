# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Sockets do
  @moduledoc """
  The connections a site keeps open to its chat platforms (#51, ADR 0095): one process for each account
  that listens in a way with `listens: :socket` (`MishkaAutomation.Channels.Platform.Guide`).

  ```
  Sockets            one supervisor on each node, rest_for_one
  ├─ Names           Registry: the account's id leads to its process
  ├─ Tasks           Task.Supervisor: what a connection hears and tells, and each start
  ├─ Links           DynamicSupervisor of the connections, none restarted by it
  └─ Keeper          starts and stops them (`MishkaAutomation.Channels.Sockets.Keeper`)
  ```

  Only the node that leads Oban's jobs keeps them. That saves sign-ins and is no promise: for a moment two
  nodes may, and the row of what was heard makes it once (`MishkaAutomation.Channels.Door`).

  ## A platform of your own

  A platform with such a way answers `c:MishkaAutomation.Channels.Platform.listen/2` with the child
  spec of its connection, a process that owns its socket. It is handed the account, and what it needs as
  a keyword list:

  | Key | What it is |
  |---|---|
  | `:site_id`, `:account_id` | whose connection it is |
  | `:name` | the name to start the process with |
  | `:tasks` | a `Task.Supervisor` for what should not hold it up |
  | `:secrets` | a function: the secrets of the account, opened now. Open them for one use, and keep them nowhere |
  | `:hear` | a function: what the platform told, as the body of a request, goes through the door. Call it in a task |
  | `:session` | what `:keep` was last handed, as JSON gives it back, or nil: where another process of this account, maybe on another node, stopped |
  | `:keep` | a function: where the connection would go on, any JSON, kept sealed. It writes before it answers, `:ok`, or `:gone` when it could not or a newer connection took over |
  | `:told` | a function: how the connection stands now, a map of `:state`, `:why`, `:code` and `:wait_ms` until its next try (`MishkaAutomation.ChannelSocket`). Answers at once |
  | `:leads?` | a function: whether this node still keeps the connections. Ask as you start, with your name taken, and answer `:ignore` when it does not; ask before each try too, and end then |

  The process is told two things as messages: `{:channel_socket, :turn_off}` when a person ended it, so the platform may
  forget it, and `{:channel_socket, :leave}` when another node goes on with it. It ends by itself after both. A
  `why` of `:not_leading` is not written down, `:off` takes the row away, and `:token` with `:stopped` makes the account fail until
  a person mends it.
  """

  use Supervisor
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.{ChannelAccount, ChannelSocket}
  alias MishkaAutomation.Channels.{Accounts, Door, Secrets}
  alias MishkaAutomation.Channels.Platform.Request
  alias MishkaAutomation.Channels.Sockets.Keeper
  alias MishkaAutomation.Hub.Error.Raised

  @engine %{private: %{ash_oban?: true}}
  @last_words_ms 6_000

  @doc false
  def start_link(opts \\ []) do
    base = Keyword.get(opts, :name, __MODULE__)
    Supervisor.start_link(__MODULE__, {base, opts}, name: base)
  end

  @impl true
  def init({base, opts}) do
    children = [
      {Registry, keys: :unique, name: names(base), listeners: [keeper(base)]},
      {Task.Supervisor, name: tasks(base)},
      {DynamicSupervisor, name: links(base), strategy: :one_for_one},
      {Keeper, Keyword.put(opts, :base, base)}
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end

  @doc false
  def names(base), do: named(base, Names)
  @doc false
  def tasks(base), do: named(base, Tasks)
  @doc false
  def links(base), do: named(base, Links)
  @doc false
  def keeper(base), do: named(base, Keeper)

  # `base` is a name in code, of the host's supervisor or a test's, never what somebody sent.
  # sobelow_skip ["DOS.ModuleConcat"]
  defp named(base, part), do: Module.concat(base, part)

  @doc "The process that keeps the connection of the account `id` on this node, or nil."
  @spec whereis(String.t(), atom()) :: pid() | nil
  def whereis(id, base \\ __MODULE__) do
    # A name stands in the registry a moment longer than its process.
    case Registry.lookup(names(base), id) do
      [{pid, _value}] -> if Process.alive?(pid), do: pid
      [] -> nil
    end
  end

  @doc "Each account with a connection on this node, by its id, with the process that keeps it."
  @spec running(atom()) :: %{String.t() => pid()}
  def running(base) do
    for {id, pid} <-
          Registry.select(names(base), [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}]),
        Process.alive?(pid),
        into: %{},
        do: {id, pid}
  end

  @doc """
  Ends every connection of this node for another one to go on with, and starts none any more: the server
  stops. Answers once each has said its last word, six seconds at most.
  """
  @spec leave(atom()) :: :ok
  def leave(base \\ __MODULE__) do
    # A start that was under way when it left is over with its task, and left nothing behind.
    refs =
      for pid <- Keeper.leave(base) ++ Task.Supervisor.children(tasks(base)),
          do: Process.monitor(pid)

    timer = Process.send_after(self(), :long_enough, @last_words_ms)
    gone(refs)
    Process.cancel_timer(timer)
    :ok
  end

  defp gone([]), do: :ok

  defp gone(refs) do
    receive do
      {:DOWN, ref, :process, _pid, _why} -> refs |> List.delete(ref) |> gone()
      :long_enough -> :ok
    end
  end

  @doc """
  Starts the connection of the account `id` of the site `site_id` under `base`, unless it is there, the
  account may listen no more, or this node leads no more.
  """
  @spec start(String.t(), String.t(), atom()) :: :ok
  def start(site_id, id, base) do
    with %ChannelAccount{} = account <- account(site_id, id),
         {:ok, platform} <- Accounts.platform(account) do
      spec =
        account
        |> Accounts.value(platform, nil)
        |> platform.listen(link(account, base) ++ [session: kept(account)])
        |> Supervisor.child_spec(id: id, restart: :temporary)

      started(DynamicSupervisor.start_child(links(base), spec))
    else
      _not_here -> :ok
    end
  end

  defp started({:ok, _pid}), do: :ok
  defp started({:error, {:already_started, _pid}}), do: :ok
  defp started(:ignore), do: :ok

  defp link(%{site_id: site_id, id: id} = account, base) do
    link_id = Ash.UUIDv7.generate()

    [
      site_id: site_id,
      account_id: id,
      name: {:via, Registry, {names(base), id}},
      tasks: tasks(base),
      secrets: fn -> secrets(site_id, id) end,
      hear: &hear(site_id, id, &1),
      keep: &keep(account, link_id, &1),
      told: &told(account, link_id, &1, base),
      leads?: fn -> Keeper.leads?(base) end
    ]
  end

  defp account(site_id, id) do
    ChannelAccount
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(id == ^id and state in [:connected, :paused])
    |> Ash.read_one!()
  end

  defp secrets(site_id, id) do
    with %ChannelAccount{} = account <- account(site_id, id),
         {:ok, platform} <- Accounts.platform(account) do
      Accounts.value(account, platform, nil).secrets
    else
      _not_here -> %{}
    end
  end

  defp kept(account) do
    with %ChannelSocket{sealed_session: sealed} when is_binary(sealed) <- row(account),
         session when is_binary(session) <- Secrets.open_handle(sealed) do
      JSON.decode!(session)
    else
      _none -> nil
    end
  end

  defp row(%{site_id: site_id, id: id}) do
    ChannelSocket
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(account_id == ^id)
    |> Ash.read_one!()
  end

  # Only the connection that wrote the row last keeps its place there.
  defp keep(%{site_id: site_id, id: id}, link_id, session) do
    sealed = session && session |> JSON.encode!() |> Secrets.seal_handle()

    ChannelSocket
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(account_id == ^id and link_id == ^link_id)
    |> Ash.bulk_update(:keep, %{sealed_session: sealed},
      tenant: site_id,
      context: @engine,
      strategy: :atomic,
      return_records?: true,
      return_errors?: true
    )
    |> case do
      %{status: :success, records: [_row]} -> :ok
      %{status: :success} -> :gone
      %{errors: errors} -> unwritten(id, errors)
    end
  end

  # It is said once, and the connection goes on: the row is written again with the next change.
  defp unwritten(id, why) do
    Logger.warning(
      "How the kept connection of the account #{id} stands could not be written: #{Raised.kinds(why)}"
    )

    :gone
  end

  defp hear(site_id, id, body) do
    {:ok, request} = Request.builder(%{body: body, at: DateTime.utc_now()})
    Door.take(site_id, id, request)
  end

  # The time is the connection's, and the write is a task's.
  defp told(_account, _link_id, %{why: :not_leading}, _base), do: :ok

  defp told(account, link_id, %{why: :off}, base),
    do: in_task(base, fn -> forget(account, link_id) end)

  defp told(account, link_id, stands, base) do
    now = DateTime.utc_now()

    row = %{
      account_id: account.id,
      link_id: link_id,
      state: stands.state,
      why: stands.why && to_string(stands.why),
      code: stands.code,
      since: now,
      next_at: if(stands.wait_ms > 0, do: DateTime.add(now, stands.wait_ms, :millisecond))
    }

    in_task(base, fn -> write(account, row) end)
  end

  defp in_task(base, fun) do
    {:ok, _task} = Task.Supervisor.start_child(tasks(base), fun)
    :ok
  end

  defp forget(%{site_id: site_id, id: id}, link_id) do
    ChannelSocket
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(account_id == ^id and link_id == ^link_id)
    |> Ash.bulk_destroy!(:reset, %{},
      tenant: site_id,
      context: @engine,
      strategy: :atomic,
      return_records?: true,
      notify?: true
    )
  end

  defp write(%{site_id: site_id} = account, row) do
    ChannelSocket
    |> Ash.Changeset.for_create(:tell, row, tenant: site_id, context: @engine)
    |> Ash.create()
    |> case do
      {:ok, _row} -> :ok
      {:error, why} -> unwritten(account.id, why)
    end

    if row.state == :stopped and row.why == "token", do: failing(account)
    :ok
  end

  # The same end as when a message is refused for the token (`MishkaAutomation.Channels.Outbox`). The write holds for
  # a connected account alone, so one a person held or ended meanwhile stays as they left it.
  defp failing(%{site_id: site_id} = account) do
    {:ok, platform} = Accounts.platform(account)

    failure =
      gettext(
        "{$chat} does not know the token of this account any more. Connect it again with a new one.",
        chat: platform.info().label
      )

    account
    |> Ash.Changeset.for_update(:spoken_with, %{state: :failing, failure: failure},
      tenant: site_id,
      context: @engine
    )
    |> Ash.update()
  end
end
