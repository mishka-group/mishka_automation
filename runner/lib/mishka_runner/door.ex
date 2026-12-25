# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door do
  @moduledoc """
  The only way out of a box that has no network: a socket in a folder the box gets. It speaks as an
  HTTPS proxy that opens a tunnel to port 443 of a name on the list the site signed, and to nothing else.

      {:ok, door} = Door.start_link(folder: folder, hosts: ["hex.pm", "repo.hex.pm"])
      Door.said(door)["refused"]
      #=> [%{"what" => "host", "name" => "example.com", "times" => 2}]

  For an agent it has more addresses, `/model`, `/hub` and `/submits/…` (`MishkaRunner.Door.Route`). One door is one
  try of one task, so nothing in the box has to say who it is, and no key is in there. It counts what the
  models cost (`MishkaRunner.Door.Sums`) and keeps that in the file `:keep` before and after each call, so a
  program that starts again goes on from it.

  A name is looked up here, not in the box, and the tunnel goes to the address that was looked at: one
  of this machine or of its own network is refused, whatever name leads to it. A tunnel carries TLS for
  the name it was asked for and closes for another (`MishkaRunner.Door.Hello`); what is said after that is
  between the box and the host. The door closes with the process that opened it, and its list is the one of
  that work until then.

  Limits: 100 tunnels at once, one where nobody says anything for five minutes is closed, and the questions to
  `/model` and `/hub` that are read at once have 128 MB together.
  """

  use GenServer

  require Logger

  alias MishkaRunner.{Door.Hello, Door.Route, Door.Sums, Home, Shape}

  @tunnels 100
  @headers 100
  @wait 15_000
  @quiet 300_000
  @port 443
  @held 128_000_000
  # A side that said all it had to say still hears the other one to its end.
  @socket [active: false, exit_on_close: false, send_timeout: @quiet, send_timeout_close: true]

  @type found :: {:ok, [{:inet.ip_address(), :inet.port_number()}]} | {:error, term()}

  @doc """
  Opens it at `s` in `:folder`, for `:hosts`. It is `:ignore` when the socket cannot be made, as when the
  path is too long for one.

    * `:model` and `:hub`, a `t:MishkaRunner.Door.Route.model/0` and a `t:MishkaRunner.Door.Route.hub/0`;
    * `:tell`, a process that gets `{door, :handed_in}` when the site took the task, and `{door, :over}` when a
      question is refused since the limit is reached;
    * `:prices` and `:dollars`, as the envelope says them, and `:keep`, the file of the sums;
    * for a test `:find`, which answers the addresses of a name (`find/1`), `:quiet`, how long a tunnel may be
      silent in milliseconds, and `:http`, more options of Req.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, {self(), opts})

  @doc "What it counted so far, as the report to the site says it (`MishkaRunner.Door.Sums.said/1`)."
  @spec said(pid()) :: %{String.t() => term()}
  def said(door), do: GenServer.call(door, :said)

  @doc "The hosts that were asked for and are not on the list, each with how often: what a check tells of its door."
  @spec refused(pid()) :: [%{String.t() => String.t() | pos_integer()}]
  def refused(door) do
    for %{"what" => "host", "name" => host, "times" => times} <- said(door)["refused"],
        do: %{"host" => host, "times" => times}
  end

  @doc "Counts that the box asked for a `host` or a `model` it may not reach."
  @spec turned_away(pid(), String.t(), String.t()) :: :ok
  def turned_away(door, what, name), do: GenServer.cast(door, {:refused, what, name})

  @doc """
  Lets a call of `model` out that uses `most` at the most, once there is room for it under the limit
  (`MishkaRunner.Door.Sums.room/3`). When the process that asked ends without `close/3`, it is counted at that most.
  """
  @spec open(pid(), String.t(), Sums.used()) :: {:ok, reference()} | {:refuse, String.t()}
  def open(door, model, most), do: GenServer.call(door, {:open, model, most}, :infinity)

  @doc "Counts what the call `ref` used, or nothing for one that was never answered."
  @spec close(pid(), reference(), map() | :nothing) :: :ok
  def close(door, ref, used), do: GenServer.call(door, {:close, ref, used})

  @doc "Whether there is room for a question of `bytes`. The process that asks has it until it ends."
  @spec hold(pid(), non_neg_integer()) :: :ok | :full
  def hold(door, bytes), do: GenServer.call(door, {:hold, bytes})

  @doc "Counts that the task was handed in, by a call of the site's tools."
  @spec hand_in(pid()) :: :ok
  def hand_in(door), do: GenServer.call(door, :hand_in)

  @doc "Whether the task was handed in since the door opened."
  @spec handed_in?(pid()) :: boolean()
  def handed_in?(door), do: GenServer.call(door, :handed_in?)

  @doc "Opens the address `token` of a hand-in, which the site gave to this box."
  @spec give(pid(), String.t()) :: :ok
  def give(door, token), do: GenServer.call(door, {:give, token})

  @doc "Whether the site gave the address `token` to this box."
  @spec given?(pid(), String.t()) :: boolean()
  def given?(door, token), do: GenServer.call(door, {:given?, token})

  @doc "The address of the door for a program in the box."
  @spec address() :: String.t()
  def address, do: "http://127.0.0.1:41414"

  @doc "The addresses of `host` that are out in the world."
  @spec find(String.t()) :: found()
  def find(host), do: addresses(host, &public?/1)

  @doc "The addresses of `host` that are of this machine or of its own network."
  @spec near(String.t()) :: found()
  def near(host), do: addresses(host, &(not public?(&1)))

  defp addresses(host, wanted?) do
    name = String.to_charlist(host)

    addresses =
      for family <- [:inet, :inet6],
          {:ok, found} <- [:inet.getaddrs(name, family, @wait)],
          address <- found,
          wanted?.(address),
          do: {address, @port}

    if addresses == [], do: {:error, :nothing_found}, else: {:ok, addresses}
  end

  @doc """
  Whether `address` is out in the world: not of this machine, of a network of one's own, or of a kind
  that leads back into one.
  """
  @spec public?(:inet.ip_address()) :: boolean()
  def public?({a, _b, _c, _d}) when a in [0, 10, 127] or a >= 224, do: false
  def public?({100, b, _c, _d}) when b in 64..127, do: false
  def public?({169, 254, _c, _d}), do: false
  def public?({172, b, _c, _d}) when b in 16..31, do: false
  def public?({192, 168, _c, _d}), do: false
  def public?({192, 0, c, _d}) when c in [0, 2], do: false
  def public?({192, 88, 99, _d}), do: false
  def public?({198, b, _c, _d}) when b in 18..19, do: false
  def public?({198, 51, 100, _d}), do: false
  def public?({203, 0, 113, _d}), do: false
  def public?({_a, _b, _c, _d}), do: true

  # Of IPv6 only what is given out to the world, without its tunnels and its examples.
  def public?({0x2001, b, _, _, _, _, _, _}) when b < 0x200 or b == 0x0DB8, do: false
  def public?({0x2002, _, _, _, _, _, _, _}), do: false
  def public?({0x3FFF, b, _, _, _, _, _, _}) when b < 0x1000, do: false
  def public?({a, _, _, _, _, _, _, _}), do: a in 0x2000..0x3FFF

  @impl true
  def init({opener, opts}) do
    path = opts |> Keyword.fetch!(:folder) |> Path.join("s")
    File.rm(path)

    listen =
      [:binary, ifaddr: {:local, path}, packet: :http_bin, packet_size: 8_192, backlog: @tunnels] ++
        @socket

    case :gen_tcp.listen(0, listen) do
      {:ok, socket} ->
        {:ok, tunnels} = Task.Supervisor.start_link(max_children: @tunnels)

        door = %{
          hosts: Keyword.fetch!(opts, :hosts),
          find: Keyword.get(opts, :find, &find/1),
          quiet: Keyword.get(opts, :quiet, @quiet),
          model: opts[:model],
          hub: opts[:hub],
          http: Keyword.get(opts, :http, []),
          asked: self()
        }

        spawn_link(fn -> accept(socket, tunnels, door) end)
        # A link alone would keep it open when its opener ends well.
        Process.monitor(opener)

        {:ok,
         kept(%{
           socket: socket,
           opener: opener,
           sums: sums(opts),
           keep: opts[:keep],
           tell: opts[:tell],
           waiting: [],
           held: %{},
           handed_in?: false,
           given: nil
         })}

      {:error, why} ->
        Logger.warning("The way out at #{path} was not made: #{inspect(why)}.")
        :ignore
    end
  end

  defp sums(opts) do
    sums = Sums.new(Keyword.get(opts, :prices, []), opts[:dollars])

    case opts[:keep] && Home.read(opts[:keep]) do
      {:ok, kept} -> Sums.read(sums, kept)
      _new -> sums
    end
  end

  defp kept(%{keep: nil} = state), do: state

  defp kept(state) do
    Home.write!(state.keep, Sums.dump(state.sums))
    state
  end

  @impl true
  def handle_call(:said, _from, state), do: {:reply, Sums.said(state.sums), state}

  def handle_call(:hand_in, _from, state) do
    tell(state, :handed_in)
    {:reply, :ok, %{state | handed_in?: true}}
  end

  # A new one ends the one before, as on the site.
  def handle_call({:give, token}, _from, state), do: {:reply, :ok, %{state | given: token}}

  def handle_call({:given?, token}, _from, state), do: {:reply, state.given == token, state}

  def handle_call(:handed_in?, _from, state), do: {:reply, state.handed_in?, state}

  def handle_call({:hold, bytes}, {pid, _tag}, %{held: held} = state) do
    if (held |> Map.values() |> Enum.sum()) + bytes > @held,
      do: {:reply, :full, state},
      else: {:reply, :ok, %{state | held: Map.put(held, Process.monitor(pid), bytes)}}
  end

  def handle_call({:open, model, most}, {pid, _tag} = from, state) do
    call = %{ref: Process.monitor(pid), from: from, model: model, most: most}
    {:noreply, admitted(%{state | waiting: state.waiting ++ [call]})}
  end

  def handle_call({:close, ref, used}, _from, state) do
    Process.demonitor(ref, [:flush])
    {:reply, :ok, closed(state, ref, used)}
  end

  @impl true
  def handle_cast({:refused, what, name}, state),
    do: {:noreply, kept(%{state | sums: Sums.refuse(state.sums, what, name)})}

  @impl true
  def handle_info({:DOWN, _ref, :process, opener, _why}, %{opener: opener} = state),
    do: {:stop, :shutdown, state}

  def handle_info({:DOWN, ref, :process, _pid, _why}, %{held: held} = state)
      when is_map_key(held, ref),
      do: {:noreply, %{state | held: Map.delete(held, ref)}}

  def handle_info({:DOWN, ref, :process, _pid, _why}, state) do
    waiting = Enum.reject(state.waiting, &(&1.ref == ref))
    {:noreply, closed(%{state | waiting: waiting}, ref, %{})}
  end

  # Who hears that the door is gone finds nobody at its address: the VM closes a socket only after the
  # process it belongs to has ended.
  @impl true
  def terminate(_why, state), do: :gen_tcp.close(state.socket)

  # It is in the file before the box hears of the answer's end.
  defp closed(state, ref, used),
    do: %{state | sums: Sums.close(state.sums, ref, used)} |> kept() |> admitted()

  defp tell(%{tell: nil}, _what), do: :ok
  defp tell(%{tell: pid}, what), do: send(pid, {self(), what})

  # The calls that wait go out in their order, as far as there is room.
  defp admitted(%{waiting: []} = state), do: state

  defp admitted(%{waiting: [call | waiting]} = state) do
    case Sums.room(state.sums, call.model, call.most) do
      :wait ->
        state

      :go ->
        state = kept(%{state | sums: Sums.open(state.sums, call.ref, call.model, call.most)})
        GenServer.reply(call.from, {:ok, call.ref})
        admitted(%{state | waiting: waiting})

      {:refuse, _why} = refused ->
        Process.demonitor(call.ref, [:flush])
        GenServer.reply(call.from, refused)
        if Sums.over?(state.sums), do: tell(state, :over)
        admitted(%{state | waiting: waiting})
    end
  end

  defp accept(socket, tunnels, door) do
    case :gen_tcp.accept(socket) do
      {:ok, client} ->
        given(client, tunnels, door)
        accept(socket, tunnels, door)

      # The door was closed.
      {:error, :closed} ->
        :ok
    end
  end

  # One tunnel more than there may be is closed at once.
  defp given(client, tunnels, door) do
    serve = fn ->
      receive do
        :yours -> serve(client, door)
      end
    end

    case Task.Supervisor.start_child(tunnels, serve) do
      {:ok, pid} ->
        :gen_tcp.controlling_process(client, pid)
        send(pid, :yours)

      {:error, :max_children} ->
        :gen_tcp.close(client)
    end
  end

  defp serve(client, door) do
    case asked(client) do
      {:ok, {:tunnel, host}} -> through(client, host, door)
      {:ok, {:route, request}} -> client |> Route.serve(request, door) |> over(client)
      refused -> over(refused, client)
    end
  end

  defp through(client, host, door) do
    with :ok <- listed(host, door),
         {:ok, server} <- reach(host, door),
         :ok <- :gen_tcp.send(client, "HTTP/1.1 200 Connection established\r\n\r\n") do
      tunnel(client, server, host, door)
    else
      refused -> over(refused, client)
    end
  end

  defp over({:refuse, status, why}, client) do
    :gen_tcp.send(client, answer(status, why))
    :gen_tcp.shutdown(client, :write)
    unread(client, 100)
  end

  defp over(_answered_or_gone, client), do: :gen_tcp.shutdown(client, :write)

  # What is left unread when a socket is closed would take the answer along.
  defp unread(_client, 0), do: :ok

  defp unread(client, left) do
    with {:ok, _data} <- :gen_tcp.recv(client, 0, 1_000), do: unread(client, left - 1)
  end

  # An error as the makers of models write one, so an agent shows the sentence.
  defp answer(status, why) do
    said = JSON.encode!(%{type: "error", error: %{type: "permission_error", message: why}})

    "HTTP/1.1 #{status}\r\ncontent-type: application/json\r\n" <>
      "content-length: #{byte_size(said)}\r\nconnection: close\r\n\r\n#{said}"
  end

  defp asked(client) do
    with {:ok, {:http_request, method, to, _version}} <- :gen_tcp.recv(client, 0, @wait),
         {:ok, headers} <- headers(client, @headers, %{}) do
      wanted(method, to, headers)
    else
      {:refuse, _status, _why} = refused -> refused
      _broken -> {:error, :broken}
    end
  end

  defp headers(_client, 0, _read),
    do: {:refuse, "431 Too Large", "That is too much to ask with."}

  # A name that comes twice has its first value.
  defp headers(client, left, read) do
    case :gen_tcp.recv(client, 0, @wait) do
      {:ok, :http_eoh} ->
        :inet.setopts(client, packet: :raw)
        {:ok, read}

      {:ok, {:http_header, _, name, _, value}} ->
        headers(
          client,
          left - 1,
          Map.put_new(read, name |> to_string() |> String.downcase(), value)
        )

      _broken ->
        {:error, :broken}
    end
  end

  defp wanted("CONNECT", {:scheme, host, "443"}, _headers),
    do: {:ok, {:tunnel, String.downcase(host)}}

  defp wanted(method, {:abs_path, path}, headers), do: {:ok, {:route, {method, path, headers}}}

  defp wanted(_method, _to, _headers),
    do: {:refuse, "403 Forbidden", "Only https:// addresses can be reached from this box."}

  defp listed(host, %{hosts: hosts} = door) do
    if host in hosts do
      :ok
    else
      if Shape.host?(host), do: turned_away(door.asked, "host", host)
      {:refuse, "403 Forbidden", "The site does not let this box reach #{inspect(host)}."}
    end
  end

  defp reach(host, door) do
    with {:ok, addresses} <- door.find.(host),
         {:ok, server} <- first(addresses) do
      {:ok, server}
    else
      {:error, why} ->
        Logger.warning("The box asked for #{host}, which was not reached: #{inspect(why)}.")
        {:refuse, "502 Bad Gateway", "#{host} was not reached."}
    end
  end

  defp first(addresses) do
    Enum.reduce_while(addresses, {:error, :nothing_found}, fn {address, port}, _before ->
      case :gen_tcp.connect(address, port, [:binary | @socket], @wait) do
        {:ok, server} -> {:halt, {:ok, server}}
        error -> {:cont, error}
      end
    end)
  end

  # Nothing the box says reaches the host before it named it.
  defp tunnel(client, server, host, door) do
    case greeting(client, "", min(@wait, door.quiet)) do
      {:hello, ^host, hello, rest} ->
        :gen_tcp.send(server, hello)
        both_ways(client, server, rest, host, door)

      :gone ->
        :ok

      other ->
        wrong(other, client, host, door)
    end

    :gen_tcp.shutdown(client, :write)
    :gen_tcp.close(server)
  end

  # Each side has a process of its own, so one that does not listen holds only what is meant for it.
  # `said` counts what came from either, since a long download is one side saying nothing.
  defp both_ways(client, server, rest, host, door) do
    said = :counters.new(1, [])
    back = Task.async(fn -> pour(server, client, said, door.quiet) end)

    case again(client, server, rest, host, door) do
      :ok ->
        pour(client, server, said, door.quiet)
        Task.await(back, :infinity)

      other ->
        Task.shutdown(back, :brutal_kill)
        wrong(other, client, host, door)
    end
  end

  # A host may ask for the hello once more, which is in clear too. From the first word on that is no hello,
  # the rest is between the two.
  defp again(client, server, said, host, door) do
    case greeting(client, said, door.quiet) do
      {:hello, ^host, hello, rest} ->
        :gen_tcp.send(server, hello)
        again(client, server, rest, host, door)

      {:change, word, rest} ->
        :gen_tcp.send(server, word)
        again(client, server, rest, host, door)

      {:over, said} ->
        :gen_tcp.send(server, said)
        :ok

      :gone ->
        :ok

      other ->
        other
    end
  end

  defp greeting(client, said, wait) do
    case Hello.next(said) do
      :more ->
        case :gen_tcp.recv(client, 0, wait) do
          {:ok, more} -> greeting(client, said <> more, wait)
          {:error, _quiet_or_closed} -> :gone
        end

      :over ->
        {:over, said}

      other ->
        other
    end
  end

  # The alert of TLS for a name that is not known, so the program says more than that it was cut off.
  defp wrong(greeting, client, host, door) do
    with {:hello, name, _hello, _rest} <- greeting,
         true <- Shape.host?(name),
         do: turned_away(door.asked, "host", name)

    Logger.warning("A tunnel to #{host} was closed, since it was not opened for that name.")
    :gen_tcp.send(client, <<21, 3, 3, 2::16, 2, 112>>)
    :gen_tcp.shutdown(client, :write)
    unread(client, 100)
  end

  defp pour(from, to, said, quiet) do
    before = :counters.get(said, 1)

    with {:ok, data} <- :gen_tcp.recv(from, 0, quiet),
         :counters.add(said, 1, 1),
         :ok <- :gen_tcp.send(to, data) do
      pour(from, to, said, quiet)
    else
      {:error, :timeout} ->
        if :counters.get(said, 1) == before,
          do: :gen_tcp.shutdown(to, :write),
          else: pour(from, to, said, quiet)

      {:error, _over} ->
        :gen_tcp.shutdown(to, :write)
    end
  end
end
