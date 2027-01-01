# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.RouteTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import MishkaRunner.Test.Upstream, only: [whole: 2, whole: 3, stream: 0, event: 1]

  alias MishkaRunner.{Door, Home}
  alias MishkaRunner.Door.Wires.{Anthropic, Chat, Responses}
  alias MishkaRunner.Test.Upstream

  @key "the-key-of-the-machine"
  @token "the-token-of-the-task"
  @price %{model: "small", in: 1.0, out: 5.0, cache_read: 0.1, cache_write: 1.25}
  @question %{"model" => "small", "max_tokens" => 100, "messages" => []}
  @answer %{
    "type" => "message",
    "content" => [],
    "usage" => %{"input_tokens" => 1_000, "output_tokens" => 200}
  }

  setup do
    # The path of a socket is short, and a test's own folder is not.
    folder = Path.join(System.tmp_dir!(), "route-#{System.unique_integer([:positive])}")
    File.mkdir_p!(folder)
    on_exit(fn -> File.rm_rf!(folder) end)
    %{folder: folder, keep: Path.join(folder, "sums")}
  end

  defp door(context, port, changes \\ []) do
    model =
      Map.merge(
        %{
          address: "http://127.0.0.1:#{port}",
          wire: Anthropic,
          key: fn -> @key end,
          models: %{"small" => "small", "of/small" => "small", "other" => "other"},
          near?: true
        },
        Map.new(changes[:model] || [])
      )

    start_supervised!(
      {Door,
       Keyword.merge(
         [
           folder: context.folder,
           keep: context.keep,
           hosts: [],
           prices: [@price],
           hub: %{address: "http://127.0.0.1:#{port}/tools/here", token: fn -> @token end}
         ],
         Keyword.put(changes, :model, model)
       )}
    )
  end

  defp send_to(%{folder: folder}, said) do
    {:ok, box} = :gen_tcp.connect({:local, Path.join(folder, "s")}, 0, [:binary, active: false])
    :ok = :gen_tcp.send(box, said)
    box
  end

  defp request(line, body, headers \\ []) do
    body = if is_binary(body), do: body, else: JSON.encode!(body)

    headers = [
      {"content-length", byte_size(body)},
      {"content-type", "application/json"} | headers
    ]

    [
      "#{line} HTTP/1.1\r\n",
      for({name, value} <- headers, do: "#{name}: #{value}\r\n"),
      "\r\n",
      body
    ]
  end

  defp ask(context, line, body, headers \\ []),
    do: context |> send_to(request(line, body, headers)) |> rest()

  defp rest(socket, said \\ "") do
    case :gen_tcp.recv(socket, 0, 10_000) do
      {:ok, more} -> rest(socket, said <> more)
      {:error, :closed} -> said
    end
  end

  # The parts of a chunked answer, and whether it says that it is whole.
  defp chunks(said) do
    [_head, parts] = String.split(said, "\r\n\r\n", parts: 2)
    {chunk(parts, ""), String.ends_with?(said, "0\r\n\r\n")}
  end

  defp chunk(said, read) do
    with [size, rest] <- String.split(said, "\r\n", parts: 2),
         {size, ""} when size > 0 <- Integer.parse(size, 16) do
      <<data::binary-size(^size), "\r\n", rest::binary>> = rest
      chunk(rest, read <> data)
    else
      _end -> read
    end
  end

  defp tokens(door), do: Door.said(door)["tokens"]

  test "a question goes on with the key of the machine and without what the box sent as one",
       context do
    port = Upstream.start(& &1.(whole(200, @answer, "set-cookie: a=b\r\nrequest-id: r1\r\n")))
    door = door(context, port)

    said =
      ask(context, "POST /model/v1/messages?beta=true", @question, [
        {"X-Api-Key", "of-the-box"},
        {"Authorization", "Bearer of-the-box"},
        {"Cookie", "of=box"},
        {"Host", "elsewhere.test"},
        {"X-Forwarded-Host", "elsewhere.test"},
        {"User-Agent", "agent/2.6.7"},
        {"X-OpenCode-Session", "ses_1"},
        {"Anthropic-Version", "2023-06-01"}
      ])

    assert_receive {:asked, "POST /v1/messages?beta=true HTTP/1.1", headers, body}
    assert %{"x-api-key" => @key, "anthropic-version" => "2023-06-01"} = headers
    assert headers["accept-encoding"] == "identity"
    assert %{"user-agent" => "agent/2.6.7", "x-opencode-session" => "ses_1"} = headers

    refute inspect(headers) =~ "of-the-box" or inspect(headers) =~ "elsewhere" or
             is_map_key(headers, "cookie")

    assert JSON.decode!(body) == @question

    assert said =~ "HTTP/1.1 200" and said =~ "request-id: r1" and said =~ ~s("output_tokens":200)
    refute said =~ "set-cookie"
    refute said =~ @key

    assert [%{"model" => "small", "calls" => 1, "in" => 1_000, "out" => 200}] = tokens(door)
    assert Door.said(door)["spent"] == 0.002
  end

  test "the tools of the site are asked with the token of the task, at their one address",
       context do
    port = Upstream.start(& &1.(whole(200, %{"result" => 1}, "mcp-session-id: s1\r\n")))
    door = door(context, port)

    for method <- ~w(POST GET DELETE) do
      said =
        ask(context, "#{method} /hub", %{"id" => 1}, [
          {"Authorization", "Bearer x"},
          {"Mcp-Session-Id", "s1"}
        ])

      line = "#{method} /tools/here HTTP/1.1"
      assert_receive {:asked, ^line, headers, _body}
      assert %{"authorization" => "Bearer " <> @token, "mcp-session-id" => "s1"} = headers
      refute inspect(headers) =~ @key
      assert said =~ "mcp-session-id: s1"
      assert {~s({"result":1}), true} = chunks(said)
    end

    assert ask(context, "PATCH /hub", "") =~ "405"
    assert ask(context, "GET /hub/other", "") =~ "403"
    refute_received {:asked, _line, _headers, _body}
    assert tokens(door) == []
  end

  describe "the commits of a task" do
    @patch <<"From ", 0, 255, "\n">>
    @bytes [{"content-type", "application/octet-stream"}]

    # The site gives the address `token` to the agent of the door, as `tasks.submit` answers it.
    defp hand_in_at(context, token, how \\ &%{"structuredContent" => %{"result" => &1}}) do
      result =
        how.(%{"result" => "send", "command" => "curl '#{Door.address()}/submits/#{token}'"})

      send(context.site, {:next, whole(200, %{"id" => 1, "result" => result})})
      params = %{"name" => "tasks-submit", "arguments" => %{}}
      call = %{"id" => 1, "method" => "tools/call", "params" => params}
      assert ask(context, "POST /hub", call) =~ "HTTP/1.1 200"
      assert_receive {:asked, "POST /tools/here HTTP/1.1", _headers, _body}
    end

    defp commits(context, token, said, headers \\ @bytes),
      do: context |> send_to(raw("POST /submits/#{token}", said, headers)) |> rest()

    defp raw(line, body, headers) do
      headers = [{"content-length", byte_size(body)} | headers]
      ["#{line} HTTP/1.1\r\n", for({n, v} <- headers, do: "#{n}: #{v}\r\n"), "\r\n", body]
    end

    # A site that says what it was told to say next.
    setup do
      site =
        start_supervised!(
          {Task,
           fn ->
             Stream.repeatedly(fn ->
               receive do
                 {:next, answer} -> receive(do: ({:ask, from} -> send(from, {:say, answer})))
               end
             end)
             |> Stream.run()
           end}
        )

      port =
        Upstream.start(fn send ->
          send(site, {:ask, self()})
          receive(do: ({:say, answer} -> send.(answer)))
        end)

      %{site: site, port: port, token: String.duplicate("aB-_", 11)}
    end

    test "go to the site of its tools as they are, with nothing that is ours or the box's",
         %{token: token} = context do
      door(context, context.port)

      for how <- [
            &%{"structuredContent" => %{"result" => &1}},
            &%{"structuredContent" => %{"result" => %{"result" => &1}}},
            &%{"content" => [%{"type" => "text", "text" => JSON.encode!(%{"result" => &1})}]}
          ] do
        hand_in_at(context, token, how)
        send(context.site, {:next, whole(200, %{"files" => 2})})

        said =
          commits(context, token, @patch, [
            {"Authorization", "Bearer of-the-box"},
            {"X-Forwarded-For", "10.0.0.1"},
            {"Host", "elsewhere.test"} | @bytes
          ])

        assert {~s({"files":2}), true} = chunks(said)
        line = "POST /automation/coding/submits/#{token} HTTP/1.1"
        assert_receive {:asked, ^line, headers, @patch}

        assert Map.keys(headers) --
                 ~w(accept-encoding content-type content-length host user-agent) ==
                 []

        assert headers["host"] == "127.0.0.1:#{context.port}"
        for ours <- [@key, @token, "of-the-box"], do: refute(inspect(headers) =~ ours)
      end
    end

    test "go on a connection of their own, not on one the site may be closing",
         %{token: token} = context do
      result = %{
        "structuredContent" => %{
          "result" => %{"command" => "curl '#{Door.address()}/submits/#{token}'"}
        }
      }

      port =
        Upstream.start(& &1.(whole(200, %{"id" => 1, "result" => result})), kept: true, id: :kept)

      door(context, port)
      call = %{"id" => 1, "method" => "tools/call", "params" => %{"name" => "tasks-submit"}}
      assert ask(context, "POST /hub", call) =~ "HTTP/1.1 200"
      assert commits(context, token, @patch) =~ "HTTP/1.1 200"
      assert ask(context, "POST /hub", call) =~ "HTTP/1.1 200"
    end

    test "are sent to the address the site names, which is the door", context do
      submits = Path.expand("../../../../test/fixtures/coding/door.json", __DIR__)

      assert submits |> File.read!() |> JSON.decode!() == %{
               "submits" => Door.address() <> "/submits/"
             }

      assert context.token != ""
    end

    test "go nowhere before the site gave this box an address, nor to another or an older one",
         %{token: token} = context do
      door(context, context.port)
      assert commits(context, token, @patch) =~ "404"

      hand_in_at(context, token)
      newer = String.duplicate("cD01", 11)
      assert commits(context, newer, @patch) =~ "404"

      hand_in_at(context, newer)
      assert commits(context, token, @patch) =~ "404"

      # The door of the next attempt knows none of them.
      :ok = stop_supervised(Door)
      door(context, context.port)
      assert commits(context, newer, @patch) =~ "404"
      refute_received {:asked, "POST /automation" <> _line, _headers, _body}
    end

    test "go by one method, as one type, no more than the site takes, and add nothing to the address",
         %{token: token} = context do
      door(context, context.port)
      hand_in_at(context, token)

      for line <- [
            "POST /submits/",
            "POST /submits/#{token}/../../../runner/poll",
            "POST /submits/#{token}/",
            "POST /submits/#{token}?a=b",
            "POST /submits/#{token}%2f..",
            "POST /submits/@elsewhere.test/#{token}",
            "POST /automation/coding/submits/#{token}"
          ],
          do: assert(rest(send_to(context, raw(line, "x", @bytes))) =~ "HTTP/1.1 40")

      for method <- ~w(GET PUT DELETE),
          do:
            assert(
              rest(send_to(context, raw("#{method} /submits/#{token}", "", @bytes))) =~ "405"
            )

      assert commits(context, token, @patch, []) =~ "415"
      assert commits(context, token, @patch, [{"content-type", "text/html"}]) =~ "415"
      assert commits(context, token, String.duplicate("x", 2_000_001)) =~ "413"
      refute_received {:asked, "POST /automation" <> _line, _headers, _body}
    end

    test "do not follow the site to another address, and what it refuses is told without the token",
         %{token: token} = context do
      door(context, context.port)
      hand_in_at(context, token)

      away = "location: http://127.0.0.1:#{context.port}/elsewhere\r\n"
      send(context.site, {:next, whole(302, "", away)})
      said = commits(context, token, @patch)
      assert said =~ "HTTP/1.1 302"
      refute said =~ "location"

      send(context.site, {:next, whole(422, %{"error" => "Not #{token}."})})
      assert commits(context, token, @patch) =~ "Not [hidden]."

      assert_received {:asked, "POST /automation" <> _first, _headers, _body}
      assert_received {:asked, "POST /automation" <> _second, _headers, _body}
      refute_received {:asked, _line, _headers, _body}
    end

    test "leave no address in the log", %{token: token} = context do
      Logger.put_module_level(Door.Route, :info)
      on_exit(fn -> Logger.delete_module_level(Door.Route) end)
      door(context, context.port)

      log =
        capture_log([level: :info], fn ->
          hand_in_at(context, token)
          send(context.site, {:next, whole(200, %{"files" => 2})})
          commits(context, token, @patch)
          commits(context, "another", @patch)
        end)

      assert log =~ "The box asked the site for the commits: 200"
      refute log =~ token
    end
  end

  test "a task is handed in when the site took the call, by whichever name the tool was called",
       context do
    test = self()

    port =
      Upstream.start(fn send ->
        send(test, {:waits, self()})

        receive do
          {:say, %{} = result} -> send.(whole(200, %{"id" => 1, "result" => result}))
          {:say, answer} -> send.(whole(200, answer))
        end
      end)

    door = door(context, port, tell: test)

    asks = fn id, name, arguments ->
      params = %{"name" => name, "arguments" => arguments}
      %{"id" => id, "method" => "tools/call", "params" => params}
    end

    call = fn door, name, arguments, result ->
      box = send_to(context, request("POST /hub", asks.(1, name, arguments)))

      assert_receive {:waits, site}
      send(site, {:say, result})
      assert rest(box) =~ "HTTP/1.1 200"
      Door.handed_in?(door)
    end

    refute call.(door, "tasks-get", %{}, %{})
    refute call.(door, "call_tool", %{"name" => "tasks.get"}, %{})
    refute call.(door, "tasks-submit", %{}, %{"isError" => true})
    refute_received {^door, :handed_in}
    assert call.(door, "tasks-submit", %{}, %{"isError" => false})
    assert_received {^door, :handed_in}
    :ok = stop_supervised(Door)

    door = door(context, port)
    refute Door.handed_in?(door)
    assert call.(door, "call_tool", %{"name" => "tasks.submit"}, %{})
    :ok = stop_supervised(Door)

    # As the hub's own form of it sends it.
    door = door(context, port)
    refute call.(door, "call_tool", %{"input" => %{"name" => "tasks.get"}}, %{})
    refute call.(door, "call_tool", %{"input" => %{"input" => %{}}}, %{})
    assert call.(door, "call_tool", %{"input" => %{"name" => "tasks.submit"}}, %{})
    :ok = stop_supervised(Door)

    # Several calls in one question, of which each has its own answer, also as events.
    door = door(context, port)
    several = [asks.(1, "tasks.get", %{}), asks.(2, "tasks.submit", %{})]
    refused = [%{"id" => 1, "result" => %{}}, %{"id" => 2, "error" => %{"code" => 1}}]
    taken = [%{"id" => 1, "error" => %{}}, %{"id" => 2, "result" => %{}}]

    for {answer, handed_in?} <- [
          {refused, false},
          {event(hd(taken)) <> event(List.last(taken)), true}
        ] do
      box = send_to(context, request("POST /hub", several))
      assert_receive {:waits, site}
      send(site, {:say, answer})
      rest(box)
      assert Door.handed_in?(door) == handed_in?
    end
  end

  describe "a streamed answer comes as it is said, and is counted before its end" do
    for {wire, path, key, events} <- [
          {Anthropic, "/v1/messages", {"x-api-key", @key},
           [
             %{
               "type" => "message_start",
               "message" => %{"usage" => %{"input_tokens" => 10, "cache_read_input_tokens" => 90}}
             },
             %{"type" => "message_delta", "usage" => %{"output_tokens" => 7}},
             %{"type" => "message_stop"}
           ]},
          {Responses, "/v1/responses", {"authorization", "Bearer " <> @key},
           [
             %{"type" => "response.created", "response" => %{}},
             %{
               "type" => "response.completed",
               "response" => %{
                 "usage" => %{
                   "input_tokens" => 100,
                   "output_tokens" => 7,
                   "input_tokens_details" => %{"cached_tokens" => 90}
                 }
               }
             }
           ]},
          {Chat, "/chat/completions", {"authorization", "Bearer " <> @key},
           [
             %{"choices" => [], "usage" => nil},
             %{
               "choices" => [],
               "usage" => %{
                 "prompt_tokens" => 100,
                 "completion_tokens" => 7,
                 "prompt_tokens_details" => %{"cached_tokens" => 90}
               }
             },
             "[DONE]"
           ]}
        ] do
      @tag wire: wire, path: path, key: key, events: Macro.escape(events)
      test inspect(wire), %{wire: wire, path: path, key: key} = context do
        {events, []} = Code.eval_quoted(context.events)
        [first | others] = Enum.map(events, &event/1)
        # An event may come in two parts.
        {half, half_too} = others |> Enum.join() |> String.split_at(25)
        test = self()

        port =
          Upstream.start(fn send ->
            send.([stream(), first])
            send(test, {:waits, self()})

            receive do
              :go_on -> send.(half)
            end

            send.(half_too)
          end)

        door = door(context, port, model: [wire: wire])
        box = send_to(context, request("POST /model" <> path, Map.put(@question, "stream", true)))

        # What was said first is there while the model still thinks.
        assert_receive {:waits, model}
        assert {:ok, said} = read_until(box, first)
        assert tokens(door) == []

        send(model, :go_on)
        assert {all, true} = chunks(said <> rest(box))
        assert all == Enum.join([first | others])
        assert [%{"in" => 10, "cache_read" => 90, "out" => 7, "calls" => 1}] = tokens(door)
        {name, value} = key
        assert_receive {:asked, _line, %{^name => ^value}, _body}
      end
    end
  end

  defp read_until(socket, what, said \\ "") do
    if said =~ what do
      {:ok, said}
    else
      with {:ok, more} <- :gen_tcp.recv(socket, 0, 10_000),
           do: read_until(socket, what, said <> more)
    end
  end

  test "a program that dies in the middle of an answer has counted it at its most", context do
    test = self()

    port =
      Upstream.start(fn send ->
        send.([
          stream(),
          event(%{"type" => "message_start", "message" => %{"usage" => %{"input_tokens" => 5}}})
        ])

        send(test, {:waits, self()})
        Process.sleep(:infinity)
      end)

    door(context, port)
    box = send_to(context, request("POST /model/v1/messages", @question))
    assert_receive {:waits, _model}
    assert {:ok, _said} = read_until(box, "message_start")
    :ok = stop_supervised(Door)

    size = @question |> JSON.encode!() |> byte_size()
    again = door(context, port)
    assert [%{"model" => "small", "calls" => 1, "in" => ^size, "out" => 100}] = tokens(again)
    assert {:ok, %{"open" => []}} = Home.read(context.keep)
    refute File.read!(context.keep) =~ @key
  end

  test "an answer that breaks off is not told as whole", context do
    port =
      Upstream.start(
        & &1.(
          "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\ncontent-length: 900\r\n\r\n: hello\n\n"
        )
      )

    door = door(context, port)

    assert {": hello\n\n", false} =
             context |> ask("POST /model/v1/messages", @question) |> chunks()

    assert [%{"out" => 100}] = tokens(door)
  end

  test "what the door does not send on", context do
    port = Upstream.start(& &1.(whole(200, @answer)))
    door = door(context, port)
    body = JSON.encode!(@question)
    long = [{"content-length", 32_000_001}]

    for {status, line, body, headers} <- [
          {404, "POST /model/v1/files", body, []},
          {404, "POST /model/v1/messages/batches", body, []},
          {404, "POST /model/v1/../v1/messages", body, []},
          {404, "POST /model/v1%2Fmessages", body, []},
          {404, "POST /model//elsewhere.test/v1/messages", body, []},
          {404, "POST /model/v1/messages?url=elsewhere.test", body, []},
          {404, "POST /models/v1/messages", body, []},
          {403, "POST /v1/messages", body, []},
          {405, "GET /model/v1/messages", body, []},
          {403, "POST /model/v1/messages", JSON.encode!(%{@question | "model" => "large"}), []},
          {400, "POST /model/v1/messages", JSON.encode!(%{@question | "model" => ["small"]}), []},
          {400, "POST /model/v1/messages", "[]", []},
          {400, "POST /model/v1/messages", "model=small", []},
          {411, "POST /model/v1/messages", body, [{"transfer-encoding", "chunked"}]},
          {415, "POST /model/v1/messages", body, [{"content-encoding", "gzip"}]}
        ] do
      said = ask(context, line, body, headers)
      assert {line, "HTTP/1.1 #{status}"} == {line, String.slice(said, 0, 12)}
      assert said =~ ~s("type":"error")
    end

    # Its length is refused before a byte of it is read.
    said =
      "POST /model/v1/messages HTTP/1.1\r\n#{for {name, value} <- long, do: "#{name}: #{value}\r\n"}\r\n"

    assert context |> send_to(said) |> rest() =~ "HTTP/1.1 413"

    refute_received {:asked, _line, _headers, _body}
    assert Door.said(door)["refused"] == [%{"what" => "model", "name" => "large", "times" => 1}]
    assert tokens(door) == []
  end

  test "a model is counted under the name the site has for it", context do
    port = Upstream.start(& &1.(whole(200, @answer)))
    door = door(context, port)
    ask(context, "POST /model/v1/messages", %{@question | "model" => "of/small"})
    assert_receive {:asked, _line, _headers, body}
    assert JSON.decode!(body)["model"] == "of/small"
    assert [%{"model" => "small"}] = tokens(door)
    assert Door.said(door)["spent"] == 0.002
  end

  test "a second question on the same connection is not read", context do
    port = Upstream.start(& &1.(whole(200, @answer)))
    door = door(context, port)
    one = request("POST /model/v1/messages", @question)
    said = context |> send_to([one, one]) |> rest()
    assert said =~ "connection: close"
    assert_receive {:asked, _line, _headers, _body}
    refute_received {:asked, _line, _headers, _body}
    assert [%{"calls" => 1}] = tokens(door)
  end

  test "over the limit in dollars nothing goes out, also after a new start", context do
    port = Upstream.start(& &1.(whole(200, put_in(@answer["usage"]["output_tokens"], 200_000))))
    door(context, port, dollars: 1)
    assert ask(context, "POST /model/v1/messages", @question) =~ "HTTP/1.1 200"
    assert_receive {:asked, _line, _headers, _body}

    for _start <- 1..2 do
      said = ask(context, "POST /model/v1/messages", @question)
      assert said =~ "HTTP/1.1 403" and said =~ "It reached the most it may cost."
      :ok = stop_supervised(Door)
      door(context, port, dollars: 1)
    end

    assert ask(context, "POST /model/v1/messages", %{@question | "model" => "other"}) =~
             "No price is known for other"

    refute_received {:asked, _line, _headers, _body}
  end

  test "who opened it hears that the limit is reached, once something more is asked", context do
    port = Upstream.start(& &1.(whole(200, put_in(@answer["usage"]["output_tokens"], 200_000))))
    door = door(context, port, dollars: 1, tell: self())
    ask(context, "POST /model/v1/messages", @question)
    refute_received {^door, :over}
    ask(context, "POST /model/v1/messages", @question)
    assert_receive {^door, :over}
  end

  test "two questions at once that could pass the limit go one after the other", context do
    test = self()

    port =
      Upstream.start(fn send ->
        send(test, {:waits, self()})

        receive do
          :go_on -> send.(whole(200, @answer))
        end
      end)

    door(context, port, dollars: 0.5)
    question = request("POST /model/v1/messages", %{@question | "max_tokens" => 90_000})
    boxes = for _box <- 1..2, do: send_to(context, question)

    assert_receive {:waits, first}
    refute_receive {:waits, _second}, 100
    send(first, :go_on)
    assert_receive {:waits, second}
    send(second, :go_on)
    for box <- boxes, do: assert(rest(box) =~ "HTTP/1.1 200")
  end

  test "counting the tokens of a question costs nothing, and an error of the maker neither",
       context do
    port =
      Upstream.start(fn send ->
        send.(whole(529, %{"type" => "error"}, "retry-after: 3\r\n"))
      end)

    door = door(context, port)
    assert ask(context, "POST /model/v1/messages/count_tokens", @question) =~ "HTTP/1.1 529"
    said = ask(context, "POST /model/v1/messages", @question)
    assert said =~ "retry-after: 3"
    assert String.ends_with?(said, ~s(\r\n\r\n{"type":"error"}))
    assert tokens(door) == []
  end

  test "an error of the maker or of the site is told without the key it was asked with",
       context do
    port =
      Upstream.start(fn send -> send.(whole(403, "of-the-machine #{@key} and #{@token}.")) end)

    door(context, port)

    for {line, says} <- [
          {"POST /model/v1/messages", "of-the-machine [hidden] and #{@token}."},
          {"POST /hub", "of-the-machine #{@key} and [hidden]."}
        ] do
      said = ask(context, line, @question)
      assert said =~ "HTTP/1.1 403"
      assert String.ends_with?(said, says)
    end

    :ok = stop_supervised(Door)
    port = Upstream.start(& &1.(whole(500, String.duplicate("x", 1_000_001))), id: :long)
    door(context, port)
    assert ask(context, "POST /model/v1/messages", @question) =~ "an error that has no end"
  end

  test "a question for which there is no room comes back later", context do
    port = Upstream.start(& &1.(whole(200, @answer)))
    door = door(context, port)
    :ok = Door.hold(door, 128_000_000)
    assert ask(context, "POST /model/v1/messages", @question) =~ "HTTP/1.1 503"
    refute_received {:asked, _line, _headers, _body}
  end

  test "an http:// address out in the world is not asked", context do
    door(context, 1, model: [address: "http://8.8.8.8:1"])

    log =
      capture_log(fn ->
        assert ask(context, "POST /model/v1/messages", @question) =~ "HTTP/1.1 502"
      end)

    assert log =~ "was not found in this machine's own network"
  end

  test "no answer leads to another address, and a key that is not taken is not repeated",
       context do
    port = Upstream.start(& &1.(whole(302, "", "location: http://127.0.0.1:1/\r\n")))
    door(context, port)
    said = ask(context, "POST /model/v1/messages", @question)
    assert said =~ "HTTP/1.1 302"
    refute said =~ "location"
    :ok = stop_supervised(Door)

    port = Upstream.start(& &1.(whole(401, "wrong key: " <> @key)), id: :other)
    door(context, port)

    log = capture_log(fn -> send(self(), ask(context, "POST /model/v1/messages", @question)) end)
    assert_received "HTTP/1.1 502" <> said
    assert said =~ "did not take the key"
    refute said =~ @key or log =~ @key
  end

  test "each question goes on a connection of its own, not on one the maker may be closing",
       context do
    port = Upstream.start(& &1.(whole(200, @answer)), kept: true)
    door = door(context, port)
    for _time <- 1..3, do: assert(ask(context, "POST /model/v1/messages", @question) =~ "200")
    assert [%{"calls" => 3, "in" => 3_000, "out" => 600}] = tokens(door)
  end

  test "a question that was sent and broke counts at the most, and is not sent again", context do
    port = Upstream.start(fn _send -> :ok end)
    door = door(context, port)
    assert ask(context, "POST /model/v1/messages", @question) =~ "502"
    assert [%{"calls" => 1, "out" => 100}] = tokens(door)
    assert_received {:asked, _line, _headers, _body}
    refute_received {:asked, _line, _headers, _body}
  end

  test "a log says who was asked and how it went, and nothing that was said", context do
    Logger.put_module_level(Door.Route, :info)
    on_exit(fn -> Logger.delete_module_level(Door.Route) end)
    port = Upstream.start(& &1.(whole(200, @answer)))
    door(context, port, model: [address: "http://127.0.0.1:1"])

    log =
      capture_log([level: :info], fn ->
        assert ask(
                 context,
                 "POST /model/v1/messages",
                 Map.put(@question, "system", "a secret prompt")
               ) =~ "502"

        assert ask(context, "POST /hub", %{"secret" => 1}) =~ "200"
      end)

    assert log =~ "The box asked small: econnrefused"
    for secret <- ["secret", @key, @token], do: refute(log =~ secret)
  end

  describe "a maker out in the world" do
    setup do
      kind = [digest: :sha256, key: {:namedCurve, :secp256r1}]
      name = {:Extension, {2, 5, 29, 17}, false, [dNSName: ~c"model.test"]}
      chain = %{root: kind, intermediates: [], peer: kind}
      server = %{chain | peer: [{:extensions, [name]} | kind]}

      %{server_config: server, client_config: client} =
        :public_key.pkix_test_data(%{server_chain: server, client_chain: chain})

      %{server: server, cacerts: client[:cacerts]}
    end

    test "is reached at the address that was looked at, with the certificate of its name",
         context do
      port =
        Upstream.start(& &1.(whole(200, @answer)),
          tls: Keyword.take(context.server, [:cert, :key, :cacerts])
        )

      looked = fn "model.test" -> {:ok, [{{127, 0, 0, 1}, 1}, {{127, 0, 0, 1}, port}]} end
      http = [finch: [conn_opts: [transport_opts: [cacerts: context.cacerts]]]]

      door(context, port,
        find: looked,
        http: http,
        model: [address: "https://model.test", near?: false]
      )

      # The first address does not answer, so the next one is asked.
      assert ask(context, "POST /model/v1/messages", @question) =~ "HTTP/1.1 200"
      assert_receive {:asked, _line, %{"host" => "model.test" <> _port}, _body}
      :ok = stop_supervised(Door)

      door =
        door(context, port,
          find: fn "wrong.test" -> looked.("model.test") end,
          http: http,
          keep: context.keep <> "2",
          model: [address: "https://wrong.test", near?: false]
        )

      assert ask(context, "POST /model/v1/messages", @question) =~ "HTTP/1.1 502"
      refute_received {:asked, _line, _headers, _body}
      assert tokens(door) == []
    end

    test "costs nothing when its connection never opened", context do
      # It takes the connection and says nothing, so TLS never begins.
      {:ok, silent} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, port} = :inet.port(silent)

      door =
        door(context, port,
          find: fn "model.test" -> {:ok, [{{127, 0, 0, 1}, port}]} end,
          http: [finch: [conn_opts: [transport_opts: [timeout: 1]]]],
          model: [address: "https://model.test", near?: false]
        )

      assert ask(context, "POST /model/v1/messages", @question) =~ "HTTP/1.1 502"
      assert tokens(door) == []
    end

    test "and not when its name leads into this machine's own network, or without TLS", context do
      for address <- ["https://localhost", "http://model.test"] do
        door(context, 1, find: &Door.find/1, model: [address: address, near?: false])

        log =
          capture_log(fn ->
            assert ask(context, "POST /model/v1/messages", @question) =~ "502"
          end)

        assert log =~ "was not found"
        :ok = stop_supervised(Door)
      end
    end
  end
end
