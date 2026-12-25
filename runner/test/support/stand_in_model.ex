# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Test.StandInModel do
  @moduledoc """
  Stands in for the makers of models and for the site's hub, so the real programs of the agents can do a
  small task that costs nothing. As the plug of Req it answers what the door sends on.

  The model runs `command` in the agent's shell, says that it is done, hands in once it is told to, and is
  done again. What it does next is read from the question, which holds all that happened before.
  """

  import Plug.Conn

  @doc "The plug: it sends each question to `owner` as `{:asked, path, headers, body}`."
  def plug(owner, command), do: &answer(&1, owner, command)

  defp answer(conn, owner, command) do
    {:ok, text, conn} = read_body(conn, length: 50_000_000)
    body = if text == "", do: %{}, else: JSON.decode!(text)
    send(owner, {:asked, conn.request_path, Map.new(conn.req_headers), body})

    case {conn.request_path, conn.method} do
      {"/mcp/dev", "POST"} -> hub(conn, body)
      {"/mcp/dev", _other} -> send_resp(conn, 405, "")
      {path, _post} -> model(conn, path, body, next(text, body, command))
    end
  end

  ## The hub

  @tool %{
    name: "tasks-submit",
    description: "Hands the task in.",
    inputSchema: %{type: "object", properties: %{}}
  }

  defp hub(conn, %{"id" => id, "method" => method} = body) do
    result =
      case method do
        "initialize" ->
          %{
            protocolVersion: body["params"]["protocolVersion"],
            capabilities: %{tools: %{}},
            serverInfo: %{name: "stand-in", version: "1.0.0"}
          }

        "tools/list" ->
          %{tools: [@tool]}

        "tools/call" ->
          %{content: [%{type: "text", text: "It was taken."}], isError: false}

        _other ->
          %{}
      end

    json(conn, %{jsonrpc: "2.0", id: id, result: result})
  end

  defp hub(conn, _told), do: send_resp(conn, 202, "")

  ## What the model does

  defp next(text, body, command) do
    tools = tools(body["tools"] || [])
    shell = Enum.find(tools, &(&1.name in ~w(Bash shell shell_command exec_command)))
    submit = Enum.find(tools, &(&1.name =~ "submit"))

    cond do
      # A small question of the program itself.
      shell == nil -> {:say, "A title"}
      not (text =~ "the-shell-ran") -> {:call, shell, shell(shell.name, command)}
      not (text =~ "You ended without handing in") -> {:say, "All done."}
      text =~ "It was taken." or submit == nil -> {:say, "It is handed in."}
      true -> {:call, submit, %{}}
    end
  end

  defp shell("exec_command", command), do: %{cmd: told(command)}
  defp shell("shell", command), do: %{command: told(command), description: "It works."}
  defp shell(_name, command), do: %{command: told(command)}

  # Printed in two halves, so only an answer of the shell has the word.
  defp told(command), do: command <> "\nprintf 'the-%s-ran\\n' shell"

  defp tools(tools) do
    Enum.flat_map(tools, fn
      %{"type" => "namespace", "name" => space, "tools" => tools} ->
        for tool <- tools, do: %{name: tool["name"], space: space}

      %{"function" => %{"name" => name}} ->
        [%{name: name, space: nil}]

      %{"name" => name} ->
        [%{name: name, space: nil}]

      _of_the_maker ->
        []
    end)
  end

  ## The three ways to say it

  defp model(conn, "/v1/messages/count_tokens", _body, _next),
    do: json(conn, %{input_tokens: 1_000})

  defp model(conn, "/v1/messages", body, next) do
    {block, delta, stop} =
      case next do
        {:say, text} ->
          {%{type: "text", text: ""}, %{type: "text_delta", text: text}, "end_turn"}

        {:call, tool, input} ->
          {%{type: "tool_use", id: "toolu_#{id()}", name: tool.name, input: %{}},
           %{type: "input_json_delta", partial_json: JSON.encode!(input)}, "tool_use"}
      end

    message = %{
      id: "msg_#{id()}",
      type: "message",
      role: "assistant",
      model: body["model"],
      content: [],
      stop_reason: nil,
      usage: %{input_tokens: 1_000, output_tokens: 1}
    }

    events(conn, [
      %{type: "message_start", message: message},
      %{type: "content_block_start", index: 0, content_block: block},
      %{type: "content_block_delta", index: 0, delta: delta},
      %{type: "content_block_stop", index: 0},
      %{type: "message_delta", delta: %{stop_reason: stop}, usage: %{output_tokens: 200}},
      %{type: "message_stop"}
    ])
  end

  defp model(conn, "/v1/responses", body, next) do
    item =
      case next do
        {:say, text} ->
          %{
            type: "message",
            id: "msg_#{id()}",
            role: "assistant",
            status: "completed",
            content: [%{type: "output_text", text: text, annotations: []}]
          }

        {:call, tool, input} ->
          called = %{
            type: "function_call",
            id: "fc_#{id()}",
            call_id: "call_#{id()}",
            name: tool.name,
            arguments: JSON.encode!(input),
            status: "completed"
          }

          if tool.space, do: Map.put(called, :namespace, tool.space), else: called
      end

    response = %{id: "resp_#{id()}", object: "response", model: body["model"], output: []}

    usage = %{
      input_tokens: 1_000,
      input_tokens_details: %{cached_tokens: 0},
      output_tokens: 200,
      output_tokens_details: %{reasoning_tokens: 0},
      total_tokens: 1_200
    }

    done = Map.merge(response, %{status: "completed", output: [item], usage: usage})

    events(conn, [
      %{type: "response.created", response: Map.put(response, :status, "in_progress")},
      %{type: "response.output_item.added", output_index: 0, item: item},
      %{type: "response.output_item.done", output_index: 0, item: item},
      %{type: "response.completed", response: done}
    ])
  end

  defp model(conn, "/v1/chat/completions", body, next) do
    {delta, stop} =
      case next do
        {:say, text} ->
          {%{role: "assistant", content: text}, "stop"}

        {:call, tool, input} ->
          asked = %{name: tool.name, arguments: JSON.encode!(input)}
          call = %{index: 0, id: "call_#{id()}", type: "function", function: asked}
          {%{role: "assistant", tool_calls: [call]}, "tool_calls"}
      end

    piece =
      &%{id: "c", object: "chat.completion.chunk", created: 1, model: body["model"], choices: &1}

    usage = %{prompt_tokens: 1_000, completion_tokens: 200, total_tokens: 1_200}

    events(conn, [
      piece.([%{index: 0, delta: delta, finish_reason: nil}]),
      piece.([%{index: 0, delta: %{}, finish_reason: stop}]),
      Map.put(piece.([]), :usage, usage)
    ])
  end

  defp model(conn, _unknown, _body, _next), do: send_resp(conn, 404, "")

  defp events(conn, events) do
    text =
      Enum.map_join(events, fn event ->
        name = if event[:type], do: "event: #{event.type}\n", else: ""
        "#{name}data: #{JSON.encode!(event)}\n\n"
      end)

    conn
    |> put_resp_content_type("text/event-stream")
    |> send_resp(
      200,
      text <> if(events |> hd() |> Map.has_key?(:type), do: "", else: "data: [DONE]\n\n")
    )
  end

  defp json(conn, answer) do
    conn |> put_resp_content_type("application/json") |> send_resp(200, JSON.encode!(answer))
  end

  defp id, do: Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
end
