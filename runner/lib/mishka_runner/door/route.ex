# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.Route do
  @moduledoc """
  The two addresses behind the door that are no tunnel (`MishkaRunner.Door`): `/model`, the model of the
  task, and `/hub`, the tools of the site. The box asks both in plain words and with no key; the key and
  the task's token are put on here, outside of it.

  What goes on is made anew from what the box said: a path and a header only when they are on the list
  (`c:MishkaRunner.Door.Wire.paths/0`, `c:MishkaRunner.Door.Wire.headers/0`), a body only as the data it
  holds, and only for a model of the task. No answer is followed to another address. One connection is one
  request.

  An answer goes to the box as it comes. Its tokens are counted before the last part of it does, so a
  program that dies then has not lost what was paid.
  """

  require Logger

  alias MishkaRunner.Door
  alias MishkaRunner.Door.Sums

  @model_bytes 32_000_000
  @hub_bytes 8_000_000
  @answer_bytes 64_000_000
  @piece 1_000_000
  @wait 15_000
  @quiet 600_000

  @asks ~w(accept content-type)
  # Claude Code says it beside its headers; it changes nothing that is counted.
  @queries [[], ["beta=true"]]
  # What is packed could not be counted.
  @plain {"accept-encoding", "identity"}
  @hub_asks ~w(mcp-session-id mcp-protocol-version last-event-id)
  @answers ~w(content-type retry-after retry-after-ms x-should-retry request-id x-request-id mcp-session-id)
  @methods %{GET: :get, POST: :post, DELETE: :delete}

  @type request :: {atom() | String.t(), String.t(), %{String.t() => String.t()}}

  @typedoc """
  Where the models are: the address, the `wire` that is spoken there, a function that gives the key, and the
  models of the task. A question may have another name for a model than the site, so each is given with the one
  it is counted under. `near?` lets the address be of the machine's own network.
  """
  @type model :: %{
          required(:address) => String.t(),
          required(:wire) => module(),
          required(:key) => (-> String.t()),
          required(:models) => %{String.t() => String.t()},
          optional(:near?) => boolean()
        }

  @typedoc "The address of the site's tools, and a function that gives the token of the task."
  @type hub :: %{address: String.t(), token: (-> String.t())}

  @type refusal :: {:refuse, String.t(), String.t()}

  @doc "Answers the request `method` `path` with `headers`, whose body is still to be read from `client`."
  @spec serve(:gen_tcp.socket(), request(), map()) :: :ok | refusal() | {:error, term()}
  def serve(client, {method, path, headers}, door) do
    case {path |> String.split("?") |> hd(), door} do
      {"/model" <> _below, %{model: %{} = model}} ->
        "/model" <> below = path
        model(client, {method, below, headers}, model, door)

      {"/hub", %{hub: %{} = hub}} ->
        hub(client, {@methods[method], headers}, hub, door)

      # `MishkaRunner.Boxes.Container` asks for `/` to see that the door is open, and waits for this.
      _nowhere ->
        {:refuse, "403 Forbidden", "Only https:// addresses can be reached from this box."}
    end
  end

  ## The site's tools

  defp hub(_client, {nil, _headers}, _hub, _door), do: not_so()

  defp hub(client, {method, headers}, hub, door) do
    with {:ok, body} <- body(client, headers, @hub_bytes) do
      hands_in? = body |> JSON.decode() |> hands_in?()

      ours =
        [@plain, {"authorization", "Bearer " <> hub.token.()}] ++
          sent(headers, @asks ++ @hub_asks)

      go([method: method, headers: ours, body: body], [[url: hub.address]], client, %{
        door: door,
        count: nil,
        hands_in?: hands_in?,
        who: "The site",
        name: "the site"
      })
    end
  end

  # The tool is called by its name, or by the one a client of MCP may use, or through `call_tool`.
  @hand_in ["tasks.submit", "tasks-submit"]

  defp hands_in?({:ok, %{"method" => "tools/call", "params" => %{"name" => name} = params}}),
    do:
      name in @hand_in or
        (name == "call_tool" and get_in(params, ["arguments", "name"]) in @hand_in)

  defp hands_in?(_other), do: false

  defp not_so, do: {:refuse, "405 Method Not Allowed", "This address is not asked that way."}

  ## The model

  defp model(client, {method, path, headers}, %{wire: wire} = model, door) do
    [path | query] = String.split(path, "?", parts: 2)

    with {:ok, kind} <- below(wire.paths(), path),
         :ok <- if(query in @queries, do: :ok, else: nowhere()),
         :ok <- if(method == :POST, do: :ok, else: not_so()),
         {:ok, body} <- body(client, headers, @model_bytes),
         {:ok, asked, out} <- asked(body, wire),
         {:ok, name} <- listed(asked["model"], model, door),
         {:ok, places} <- where(model, Enum.join([path | query], "?"), door) do
      ours = [@plain, wire.carries(model.key.())] ++ sent(headers, @asks ++ wire.headers())
      request = [method: :post, headers: ours, body: JSON.encode!(asked)]

      to = %{door: door, wire: wire, who: "The model", name: name}

      with {:ok, count} <- open(kind, name, Sums.most(byte_size(body), out), door),
           do: go(request, places, client, Map.put(to, :count, count))
    end
  end

  defp below(paths, path) do
    with :error <- Map.fetch(paths, path), do: nowhere()
  end

  defp nowhere, do: {:refuse, "404 Not Found", "Only the paths of asking a model are open here."}

  defp asked(body, wire) do
    with {:ok, %{} = given} <- JSON.decode(body),
         {:ok, asked, out} <- wire.ask(given) do
      {:ok, asked, out}
    else
      {:refuse, why} -> {:refuse, "403 Forbidden", why}
      _no_data -> {:refuse, "400 Bad Request", "That is no question for a model."}
    end
  end

  defp listed(name, %{models: models}, door) do
    cond do
      is_map_key(models, name) ->
        Map.fetch(models, name)

      Sums.name?(name) ->
        Door.turned_away(door.asked, "model", name)
        {:refuse, "403 Forbidden", "The task may not ask the model #{name}."}

      true ->
        {:refuse, "400 Bad Request", "The question names no model."}
    end
  end

  # The places the address leads to. It is looked up here, as for a tunnel, and what was looked at is
  # what is reached, with the certificate of its name.
  defp where(%{near?: true, address: address}, path, _door),
    do: {:ok, [[url: address <> path]]}

  defp where(%{address: address}, path, door) do
    with %URI{scheme: "https", host: host} = uri when is_binary(host) <- URI.parse(address),
         {:ok, found} <- door.find.(host) do
      {:ok, Enum.map(found, &place(&1, %{uri | path: (uri.path || "") <> path}))}
    else
      _not_found ->
        Logger.warning("The model's address #{address} was not found.")
        {:refuse, "502 Bad Gateway", "The model was not reached."}
    end
  end

  defp place({address, port}, uri) do
    port = if uri.port == 443, do: port, else: uri.port
    family = if tuple_size(address) == 8, do: [transport_opts: [inet6: true]], else: []
    found = %{uri | host: address |> :inet.ntoa() |> to_string(), port: port, authority: nil}
    [url: URI.to_string(found), connect_options: [hostname: uri.host] ++ family]
  end

  # Only a question that costs money is counted.
  defp open(:free, _model, _most, _door), do: {:ok, nil}

  defp open(:ask, model, most, door) do
    with {:refuse, why} <- Door.open(door.asked, model, most),
         do: {:refuse, "403 Forbidden", why}
  end

  ## Asking it

  defp sent(headers, names), do: for(name <- names, value = headers[name], do: {name, value})

  defp body(client, headers, most) do
    case headers do
      %{"transfer-encoding" => _in_parts} ->
        {:refuse, "411 Length Required", "Say how long it is."}

      %{"content-encoding" => _packed} ->
        {:refuse, "415 Unsupported Media Type", "Send it unpacked."}

      %{"content-length" => length} ->
        length |> Integer.parse() |> read(client, headers, most)

      _nothing ->
        {:ok, ""}
    end
  end

  defp read({length, ""}, client, headers, most) when length in 0..most//1 do
    if headers["expect"], do: :gen_tcp.send(client, "HTTP/1.1 100 Continue\r\n\r\n")
    pieces(client, length, [])
  end

  defp read({length, ""}, _client, _headers, _most) when length > 0,
    do: {:refuse, "413 Content Too Large", "That is too much for one question."}

  defp read(_length, _client, _headers, _most),
    do: {:refuse, "400 Bad Request", "Say how long it is."}

  defp pieces(_client, 0, read), do: {:ok, read |> Enum.reverse() |> IO.iodata_to_binary()}

  defp pieces(client, left, read) do
    with {:ok, piece} <- :gen_tcp.recv(client, min(left, @piece), @wait),
         do: pieces(client, left - byte_size(piece), [piece | read])
  end

  # `count` is the open call the answer closes, nil for one that costs nothing.
  defp go(request, [place | others], client, to) do
    options = [
      redirect: false,
      retry: false,
      raw: true,
      compressed: false,
      receive_timeout: @quiet,
      into: :self
    ]

    began = System.monotonic_time(:millisecond)

    case (request ++ place ++ options) |> Keyword.merge(to.door.http, &both/3) |> Req.request() do
      {:ok, answer} ->
        result = answered(answer, client, to)
        log(to, answer.status, began)
        result

      {:error, error} ->
        log(to, broken(error), began)

        if unreached?(error) and others != [],
          do: go(request, others, client, to),
          else: missed(error, to)
    end
  end

  defp missed(error, to) do
    close(to, if(unreached?(error), do: :nothing, else: %{}))
    {:refuse, "502 Bad Gateway", "#{to.who} was not reached."}
  end

  # The whole error could repeat a header.
  defp broken(%{reason: reason}) when is_atom(reason), do: reason
  defp broken(%{reason: {:tls_alert, {kind, _said}}}), do: kind
  defp broken(%name{}), do: inspect(name)

  defp both(:connect_options, ours, given),
    do: Keyword.merge(ours, given, fn _name, one, other -> one ++ other end)

  defp both(_name, _ours, given), do: given

  # Nothing was said yet, so nothing was paid.
  defp unreached?(%{reason: {:tls_alert, _said}}), do: true

  defp unreached?(%{reason: reason}),
    do: reason in [:econnrefused, :nxdomain, :ehostunreach, :enetunreach]

  defp unreached?(_error), do: false

  # What the maker says of a key it does not take may repeat a part of it.
  defp answered(%{status: 401} = answer, _client, to) do
    Req.cancel_async_response(answer)
    close(to, :nothing)
    Logger.warning("#{to.who} did not take the key it was asked with.")
    {:refuse, "502 Bad Gateway", "#{to.who} did not take the key of this machine."}
  end

  defp answered(%{status: 200} = answer, client, %{hands_in?: true} = to),
    do: whole(answer, client, to)

  defp answered(answer, client, %{count: nil}), do: passed_on(answer, client)

  defp answered(%{status: 200} = answer, client, to) do
    if answer |> Req.Response.get_header("content-type") |> Enum.any?(&(&1 =~ "event-stream")),
      do: streamed(answer, client, to),
      else: whole(answer, client, to)
  end

  defp answered(answer, client, to) do
    close(to, :nothing)
    passed_on(answer, client)
  end

  defp passed_on(answer, client) do
    send_head(client, answer)
    answer |> parts(nil, fn data, nil -> {part(client, data), nil} end) |> finish(client)
  end

  # The end of the parts is said only for an answer that came whole.
  defp finish({:whole, _state}, client), do: last(client)
  defp finish({_cut, _state}, _client), do: :ok

  defp last(client) do
    :gen_tcp.send(client, "0\r\n\r\n")
    :ok
  end

  defp streamed(answer, client, to) do
    send_head(client, answer)

    {_how, state} =
      ended =
      parts(answer, %{known: %{}, line: "", over?: false, closed?: false}, fn data, state ->
        state = data |> heard(state, to.wire) |> closed(to)
        {part(client, data), state}
      end)

    closed(%{state | over?: true}, to)
    finish(ended, client)
  end

  defp closed(%{over?: true, closed?: false} = state, to) do
    close(to, state.known)
    %{state | closed?: true}
  end

  defp closed(state, _to), do: state

  # The events of `data`, of which the last line may still go on.
  defp heard(data, state, wire) do
    {lines, [line]} = (state.line <> data) |> String.split("\n") |> Enum.split(-1)
    Enum.reduce(lines, %{state | line: line}, &event(String.trim(&1), &2, wire))
  end

  defp event("data:" <> said, state, wire) do
    case String.trim(said) do
      "[DONE]" ->
        %{state | over?: true}

      said ->
        case JSON.decode(said) do
          {:ok, %{} = event} -> learned(wire.used(event, state.known), state)
          _no_data -> state
        end
    end
  end

  defp event(_other, state, _wire), do: state

  defp learned({known, over?}, state), do: %{state | known: known, over?: state.over? or over?}

  defp whole(answer, client, to) do
    ended =
      parts(answer, {0, []}, fn data, {size, held} ->
        size = size + byte_size(data)
        {if(size > @answer_bytes, do: :stop, else: :ok), {size, [data | held]}}
      end)

    case ended do
      {:whole, {size, held}} ->
        body = Enum.reverse(held)
        body |> IO.iodata_to_binary() |> known(to)
        :gen_tcp.send(client, [head(answer, "content-length: #{size}"), body])
        :ok

      _cut ->
        close(to, %{})
        {:refuse, "502 Bad Gateway", "The answer broke off."}
    end
  end

  # The site says a call that failed inside of an answer that is well.
  defp known(body, %{hands_in?: true, door: door}),
    do: if(not (body =~ ~r/"isError"\s*:\s*true|"error"\s*:\s*\{/), do: Door.hand_in(door.asked))

  defp known(body, to), do: close(to, told(body, to.wire))

  defp told(body, wire) do
    case JSON.decode(body) do
      {:ok, %{} = answer} -> answer |> wire.used(%{}) |> elem(0)
      _no_data -> %{}
    end
  end

  # `take` gets each part of the answer as it comes and says whether to go on.
  defp parts(answer, state, take) do
    receive do
      message ->
        case Req.parse_message(answer, message) do
          {:ok, said} -> said |> taken(state, take) |> more(answer, take)
          {:error, _broken} -> {:broken, state}
          :unknown -> parts(answer, state, take)
        end
    end
  end

  defp taken(said, state, take) do
    Enum.reduce_while(said, {:more, state}, fn
      {:data, data}, {:more, state} ->
        case take.(data, state) do
          {:ok, state} -> {:cont, {:more, state}}
          {_gone, state} -> {:halt, {:stopped, state}}
        end

      :done, {:more, state} ->
        {:halt, {:whole, state}}

      {:trailers, _trailers}, going ->
        {:cont, going}
    end)
  end

  defp more({:more, state}, answer, take), do: parts(answer, state, take)

  defp more({:stopped, state}, answer, _take) do
    Req.cancel_async_response(answer)
    {:stopped, state}
  end

  defp more({:whole, state}, _answer, _take), do: {:whole, state}

  defp send_head(client, answer),
    do: :gen_tcp.send(client, head(answer, "transfer-encoding: chunked"))

  defp head(answer, length) do
    kept =
      for name <- @answers,
          value <- Req.Response.get_header(answer, name),
          do: "#{name}: #{value}\r\n"

    ["HTTP/1.1 #{answer.status} Answered\r\n", kept, length, "\r\nconnection: close\r\n\r\n"]
  end

  defp part(_client, ""), do: :ok

  defp part(client, data),
    do: :gen_tcp.send(client, [Integer.to_string(byte_size(data), 16), "\r\n", data, "\r\n"])

  defp close(%{count: nil}, _used), do: :ok
  defp close(%{count: ref, door: door}, used), do: Door.close(door.asked, ref, used)

  # Never a header, a body or a prompt.
  defp log(to, how, began),
    do:
      Logger.info(
        "The box asked #{to.name}: #{how}, #{System.monotonic_time(:millisecond) - began} ms."
      )
end
