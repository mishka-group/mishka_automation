# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door do
  @moduledoc """
  The only way out of a box that has no network: a socket in a folder the box gets, which speaks as an
  HTTPS proxy. It opens a tunnel to port 443 of a name on the list the site signed, and to nothing else.

      {:ok, door} = Door.start_link(folder: folder, hosts: ["hex.pm", "repo.hex.pm"])
      Door.refused(door)
      #=> [%{"host" => "example.com", "times" => 2}]

  A name is looked up here, not in the box, and the tunnel goes to the address that was looked at: one
  of this machine or of its own network is refused, whatever name leads to it. What is said in a tunnel
  is between the box and the host. The door closes with the process that opened it, and its list is the
  one of that work until then.

  Limits: 100 tunnels at once, and one where nobody says anything for five minutes is closed.
  """

  use GenServer

  require Logger

  @tunnels 100
  @headers 100
  @wait 15_000
  @quiet 300_000
  @listed 20
  @port 443
  # A side that said all it had to say still hears the other one to its end.
  @socket [active: false, exit_on_close: false, send_timeout: @quiet, send_timeout_close: true]

  @type found :: {:ok, [{:inet.ip_address(), :inet.port_number()}]} | {:error, term()}

  @doc """
  Opens it at `s` in `:folder`, for `:hosts`. `:find` answers the addresses of a name, for a test
  (`find/1`), and `:quiet` how long a tunnel may be silent, in milliseconds. It is `:ignore` when the socket cannot be made, as when the path is too long for one.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc "The names that were asked for and are not on the list, the first #{@listed} of them, each with how often."
  @spec refused(pid()) :: [%{String.t() => String.t() | pos_integer()}]
  def refused(door), do: GenServer.call(door, :refused)

  @doc "The addresses of `host` that are out in the world."
  @spec find(String.t()) :: found()
  def find(host) do
    name = String.to_charlist(host)

    addresses =
      for family <- [:inet, :inet6],
          {:ok, found} <- [:inet.getaddrs(name, family, @wait)],
          address <- found,
          public?(address),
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
  def init(opts) do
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
          asked: self()
        }

        spawn_link(fn -> accept(socket, tunnels, door) end)
        {:ok, %{socket: socket, refused: %{}}}

      {:error, why} ->
        Logger.warning("The way out at #{path} was not made: #{inspect(why)}.")
        :ignore
    end
  end

  @impl true
  def handle_call(:refused, _from, state) do
    listed =
      for {host, times} <- Enum.sort(state.refused), do: %{"host" => host, "times" => times}

    {:reply, listed, state}
  end

  @impl true
  def handle_cast({:refused, host}, %{refused: refused} = state) do
    if is_map_key(refused, host) or map_size(refused) < @listed,
      do: {:noreply, %{state | refused: Map.update(refused, host, 1, &(&1 + 1))}},
      else: {:noreply, state}
  end

  # One tunnel more than there may be is closed at once.
  defp accept(socket, tunnels, door) do
    {:ok, client} = :gen_tcp.accept(socket)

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

    accept(socket, tunnels, door)
  end

  defp serve(client, door) do
    with {:ok, host} <- asked(client),
         :ok <- listed(host, door),
         {:ok, server} <- reach(host, door),
         :ok <- :gen_tcp.send(client, "HTTP/1.1 200 Connection established\r\n\r\n") do
      tunnel(client, server, door.quiet)
    else
      {:refuse, status, why} ->
        :gen_tcp.send(client, answer(status, why))
        :gen_tcp.shutdown(client, :write)

      {:error, _gone} ->
        :ok
    end
  end

  defp answer(status, why) do
    "HTTP/1.1 #{status}\r\ncontent-type: text/plain\r\n" <>
      "content-length: #{byte_size(why) + 1}\r\nconnection: close\r\n\r\n#{why}\n"
  end

  defp asked(client) do
    with {:ok, {:http_request, method, to, _version}} <- :gen_tcp.recv(client, 0, @wait),
         :ok <- headers(client, @headers) do
      wanted(method, to)
    else
      {:refuse, _status, _why} = refused -> refused
      _broken -> {:error, :broken}
    end
  end

  defp headers(_client, 0), do: {:refuse, "431 Too Large", "That is too much to ask with."}

  defp headers(client, left) do
    case :gen_tcp.recv(client, 0, @wait) do
      {:ok, :http_eoh} -> :ok
      {:ok, {:http_header, _, _, _, _}} -> headers(client, left - 1)
      _broken -> {:error, :broken}
    end
  end

  defp wanted("CONNECT", {:scheme, host, "443"}), do: {:ok, String.downcase(host)}

  defp wanted(_method, _to),
    do: {:refuse, "403 Forbidden", "Only https:// addresses can be reached from this box."}

  defp listed(host, %{hosts: hosts} = door) do
    if host in hosts do
      :ok
    else
      if MishkaRunner.Shape.host?(host), do: GenServer.cast(door.asked, {:refused, host})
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

  # Each side has a process of its own, so one that does not listen holds only what is meant for it.
  # `said` counts what came from either, since a long download is one side saying nothing.
  defp tunnel(client, server, quiet) do
    :inet.setopts(client, packet: :raw)
    said = :counters.new(1, [])
    back = Task.async(fn -> pour(server, client, said, quiet) end)
    pour(client, server, said, quiet)
    Task.await(back, :infinity)
    :gen_tcp.close(server)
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
