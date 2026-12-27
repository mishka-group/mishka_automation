# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.Route do
  @moduledoc """
  The addresses behind the door that are no tunnel (`MishkaRunner.Door`): `/model`, the model of the task,
  `/hub`, the tools of the site, and `/submits/…`, where the site takes the commits of the task. The box asks
  them in plain words and with no key; the key and the task's token are put on here, outside of it.

  The commits go to the site of the hub, so the box needs no way to the rest of that site, and the site may be on
  the machine itself or on its own network. The address of a hand-in is the site's own, for one use, and only
  one that an answer of `tasks.submit` gave to this box is open here. A site over https:// has the same way.

  What goes on is made anew from what the box said: a path and a header only when they are on the list
  (`c:MishkaRunner.Door.Wire.paths/0`, `c:MishkaRunner.Door.Wire.headers/0`), a body only as the data it
  holds, and only for a model of the task. No answer is followed to another address. One connection is one
  request, on both sides of the door: one that is kept for the next request may be closed just as that goes, and
  nobody knows then whether it was done. Nor is a request sent a second time, unless it was never sent.

  An answer goes to the box as it comes. Its tokens are counted before the last part of it does, so a
  program that dies then has not lost what was paid. An answer that is an error is read whole first, and the
  key or the token is taken out of it.
  """

  require Logger

  alias MishkaRunner.Door
  alias MishkaRunner.Door.Sums

  @model_bytes 32_000_000
  @hub_bytes 8_000_000
  # What the site takes at most.
  @patch_bytes 2_000_000
  @submits "/automation/coding/submits/"
  @answer_bytes 64_000_000
  @error_bytes 1_000_000
  @piece 1_000_000
  @wait 15_000
  # Each step of opening a connection may take this long: TCP and TLS, over IPv6 and then over IPv4.
  @connect 5_000
  # Mint gives up sending after this long, so a sooner timeout is one of a connection that never opened. The
  # other errors of opening one come before that too.
  @sending 30_000
  @unopened ~w(timeout econnrefused nxdomain ehostunreach enetunreach)a
  # What TLS says of a certificate or before the two agree, and of nothing after that: no question asks for ours.
  @unagreed ~w(handshake_failure bad_certificate unsupported_certificate certificate_revoked certificate_expired
               certificate_unknown unknown_ca protocol_version insufficient_security unrecognized_name
               no_application_protocol)a
  @quiet 600_000

  @asks ~w(accept content-type)
  # Who asks, and for which conversation: gateways keep a cache by it, and some answer nobody who does not say it
  # (OpenCode's page "Go", read 2026-12-25).
  @who ~w(user-agent x-opencode-session x-claude-code-session-id)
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
  it is counted under. With `near?` the address is of the machine's own network and of nowhere else.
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

      {"/submits/" <> _below, %{hub: %{} = hub}} ->
        "/submits/" <> token = path
        submit(client, {method, token, headers}, hub, door)

      # `MishkaRunner.Boxes.Container` asks for `/` to see that the door is open, and waits for this.
      _nowhere ->
        {:refuse, "403 Forbidden", "Only https:// addresses can be reached from this box."}
    end
  end

  ## The site's tools

  defp hub(_client, {nil, _headers}, _hub, _door), do: not_so()

  defp hub(client, {method, headers}, hub, door) do
    with {:ok, body} <- body(client, headers, @hub_bytes, door) do
      token = hub.token.()

      ours =
        [@plain, {"authorization", "Bearer " <> token}] ++ sent(headers, @asks ++ @hub_asks)

      go([method: method, headers: ours, body: body], [place(hub.address)], client, %{
        door: door,
        count: nil,
        hand_ins: body |> JSON.decode() |> hand_ins(),
        secret: token,
        who: "The site",
        name: "the site"
      })
    end
  end

  defp submit(client, {:POST, token, headers}, hub, door) do
    with true <- Door.given?(door.asked, token),
         "application/octet-stream" <- headers["content-type"],
         {:ok, body} <- body(client, headers, @patch_bytes, door) do
      place = %{URI.parse(hub.address) | path: @submits <> token, query: nil, fragment: nil}
      request = [method: :post, headers: [@plain | sent(headers, @asks)], body: body]

      # It gets no token and no key: the address says which hand-in it is.
      go(request, [place |> URI.to_string() |> place()], client, %{
        door: door,
        count: nil,
        secret: token,
        who: "The site",
        name: "the site for the commits"
      })
    else
      false ->
        {:refuse, "404 Not Found", "This is not the address the site gave for the commits."}

      {_refused_or_gone, _why} = other ->
        other

      {:refuse, _status, _why} = refused ->
        refused

      _other_type ->
        {:refuse, "415 Unsupported Media Type", "Commits are sent as application/octet-stream."}
    end
  end

  defp submit(_client, _other_method, _hub, _door), do: not_so()

  # The tool is called by its name, or by the one a client of MCP may use, or through `call_tool`.
  @hand_in ["tasks.submit", "tasks-submit"]

  # The ids of the calls that hand in; one question may hold several calls.
  defp hand_ins({:ok, calls}),
    do: for(%{} = call <- List.wrap(calls), hand_in?(call), do: call["id"])

  defp hand_ins(_no_data), do: []

  defp hand_in?(%{"method" => "tools/call", "params" => %{"name" => "call_tool"} = params}) do
    case params["arguments"] do
      # The hub's own form of it.
      %{"input" => %{"name" => name}} -> name in @hand_in
      %{"name" => name} -> name in @hand_in
      _another -> false
    end
  end

  defp hand_in?(%{"method" => "tools/call", "params" => %{"name" => name}}), do: name in @hand_in
  defp hand_in?(_other), do: false

  defp not_so, do: {:refuse, "405 Method Not Allowed", "This address is not asked that way."}

  ## The model

  defp model(client, {method, path, headers}, %{wire: wire} = model, door) do
    [path | query] = String.split(path, "?", parts: 2)

    with {:ok, kind} <- below(wire.paths(), path),
         :ok <- if(query in @queries, do: :ok, else: nowhere()),
         :ok <- if(method == :POST, do: :ok, else: not_so()),
         {:ok, body} <- body(client, headers, @model_bytes, door),
         {:ok, asked, out} <- asked(body, wire),
         {:ok, name} <- listed(asked["model"], model, door),
         {:ok, places} <- where(model, Enum.join([path | query], "?"), door) do
      key = model.key.()
      ours = [@plain, wire.carries(key)] ++ sent(headers, @asks ++ @who ++ wire.headers())
      request = [method: :post, headers: ours, body: JSON.encode!(asked)]

      to = %{door: door, wire: wire, secret: key, who: "The model", name: name}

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
  defp where(%{address: address} = model, path, door) do
    near? = model[:near?] == true

    with %URI{host: host} = uri when is_binary(host) <- URI.parse(address),
         true <- near? or uri.scheme == "https",
         {:ok, found} <- if(near?, do: Door.near(host), else: door.find.(host)) do
      {:ok, Enum.map(found, &found(&1, %{uri | path: (uri.path || "") <> path}))}
    else
      _not_found ->
        Logger.warning(
          "The model's address #{address} was not found#{if near?, do: " in this machine's own network, which is where http:// is for"}."
        )

        {:refuse, "502 Bad Gateway", "The model was not reached."}
    end
  end

  defp found({address, port}, uri) do
    port = if uri.port == 443, do: port, else: uri.port
    found = %{uri | host: address |> :inet.ntoa() |> to_string(), port: port, authority: nil}
    found |> URI.to_string() |> place(hostname: uri.host)
  end

  # A connection that was used is too old for the next request at once.
  defp place(url, named \\ []) do
    family = if URI.parse(url).host =~ ":", do: [inet6: true], else: []
    opening = [transport_opts: [timeout: @connect] ++ family]
    [url: url, finch: [conn_max_idle_time: 0, conn_opts: named ++ opening]]
  end

  # Only a question that costs money is counted.
  defp open(:free, _model, _most, _door), do: {:ok, nil}

  defp open(:ask, model, most, door) do
    with {:refuse, why} <- Door.open(door.asked, model, most),
         do: {:refuse, "403 Forbidden", why}
  end

  ## Asking it

  defp sent(headers, names), do: for(name <- names, value = headers[name], do: {name, value})

  defp body(client, headers, most, door) do
    case headers do
      %{"transfer-encoding" => _in_parts} ->
        {:refuse, "411 Length Required", "Say how long it is."}

      %{"content-encoding" => _packed} ->
        {:refuse, "415 Unsupported Media Type", "Send it unpacked."}

      %{"content-length" => length} ->
        length |> Integer.parse() |> read(client, headers, most, door)

      _nothing ->
        {:ok, ""}
    end
  end

  defp read({length, ""}, client, headers, most, door) when length in 0..most//1 do
    case Door.hold(door.asked, length) do
      :ok ->
        if headers["expect"], do: :gen_tcp.send(client, "HTTP/1.1 100 Continue\r\n\r\n")
        pieces(client, length, [])

      :full ->
        {:refuse, "503 Service Unavailable", "That is too much at once. Ask again in a moment."}
    end
  end

  defp read({length, ""}, _client, _headers, _most, _door) when length > 0,
    do: {:refuse, "413 Content Too Large", "That is too much for one question."}

  defp read(_length, _client, _headers, _most, _door),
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
        sent? = sent?(error, System.monotonic_time(:millisecond) - began)

        if sent? or others == [],
          do: missed(sent?, to),
          else: go(request, others, client, to)
    end
  end

  # What was never sent costs nothing. Of the rest nobody knows, so it counts at the most.
  defp missed(sent?, to) do
    close(to, if(sent?, do: %{}, else: :nothing))
    {:refuse, "502 Bad Gateway", "#{to.who} was not reached."}
  end

  # The whole error could repeat a header.
  defp broken(%{reason: reason}) when is_atom(reason), do: reason
  defp broken(%{reason: {:tls_alert, {kind, _said}}}), do: kind
  defp broken(%name{}), do: inspect(name)

  defp both(name, ours, given) when name in [:finch, :conn_opts, :transport_opts],
    do: Keyword.merge(ours, given, &both/3)

  defp both(_name, _ours, given), do: given

  # Whether a request that ended with `error` after `spent` milliseconds may have gone out, or a part of it.
  defp sent?(_error, spent) when spent >= @sending, do: true
  defp sent?(%{reason: {:tls_alert, {kind, _said}}}, _spent), do: kind not in @unagreed
  defp sent?(%{reason: reason}, _spent), do: reason not in @unopened
  defp sent?(_error, _spent), do: true

  # What the maker says of a key it does not take may repeat a part of it.
  defp answered(%{status: 401} = answer, _client, to) do
    Req.cancel_async_response(answer)
    close(to, :nothing)
    Logger.warning("#{to.who} did not take the key it was asked with.")
    {:refuse, "502 Bad Gateway", "#{to.who} did not take the key of this machine."}
  end

  defp answered(%{status: status} = answer, client, to) when status not in 200..299 do
    close(to, :nothing)

    case collected(answer, @error_bytes) do
      {:ok, body} -> say_whole(client, answer, String.replace(body, to.secret, "[hidden]"))
      :cut -> {:refuse, "502 Bad Gateway", "#{to.who} answered with an error that has no end."}
    end
  end

  defp answered(%{status: 200} = answer, client, %{hand_ins: [_id | _more]} = to),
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
    case collected(answer, @answer_bytes) do
      {:ok, body} ->
        known(body, to)
        say_whole(client, answer, body)

      :cut ->
        close(to, %{})
        {:refuse, "502 Bad Gateway", "The answer broke off."}
    end
  end

  defp say_whole(client, answer, body) do
    :gen_tcp.send(client, [head(answer, "content-length: #{byte_size(body)}"), body])
    :ok
  end

  # All of the answer, when it is no longer than `most` and comes to its end.
  defp collected(answer, most) do
    ended =
      parts(answer, {0, []}, fn data, {size, held} ->
        size = size + byte_size(data)
        {if(size > most, do: :stop, else: :ok), {size, [data | held]}}
      end)

    case ended do
      {:whole, {_size, held}} -> {:ok, held |> Enum.reverse() |> IO.iodata_to_binary()}
      _cut -> :cut
    end
  end

  # The site says a call that failed inside of an answer that is well.
  defp known(body, %{hand_ins: ids, door: door}) do
    taken =
      for %{"id" => id, "result" => %{} = result} <- answers(body),
          id in ids and result["isError"] != true,
          do: result

    for result <- taken, token <- given(result), do: Door.give(door.asked, token)
    if taken != [], do: Door.hand_in(door.asked)
  end

  defp known(body, to), do: close(to, told(body, to.wire))

  # The token of the address in the command the site gave, wherever a client of MCP finds its answer.
  defp given(%{"structuredContent" => %{} = answer}), do: answer |> command() |> address()

  defp given(%{"content" => said}) when is_list(said) do
    for %{"text" => text} when is_binary(text) <- said,
        {:ok, answer} <- [JSON.decode(text)],
        token <- answer |> command() |> address(),
        do: token
  end

  defp given(_no_answer), do: []

  # The hub puts what a tool answers under `result`, and `call_tool` once more.
  defp command(%{"command" => command}), do: command
  defp command(%{"result" => answer}), do: command(answer)
  defp command(_no_command), do: nil

  defp address(command) when is_binary(command) do
    with [_door, token] <- String.split(command, "'" <> Door.address() <> "/submits/", parts: 2),
         [_all, token] <- Regex.run(~r/\A([A-Za-z0-9_-]{32,100})'\z/, token) do
      [token]
    else
      _another_address -> []
    end
  end

  defp address(_no_text), do: []

  # One answer, several in a list, or the events of a stream with one each.
  defp answers(body) do
    events = for "data:" <> said <- String.split(body, ["\r\n", "\n"]), do: said

    for said <- [body | events],
        {:ok, answers} <- [JSON.decode(said)],
        %{} = answer <- List.wrap(answers),
        do: answer
  end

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
