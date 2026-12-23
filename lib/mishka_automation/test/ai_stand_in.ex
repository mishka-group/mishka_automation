# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AIStandIn do
  @moduledoc """
  A model provider for a test, on a free port of `127.0.0.1`: it speaks the Anthropic Messages
  wire (`POST …/v1/messages`), the OpenAI chat-completions wire (`POST …/chat/completions`) and
  its wire of recordings (`POST …/audio/transcriptions`),
  as JSON or as a stream of server-sent events when the request asks for one, so a model call
  goes through ReqLLM itself, over TCP, with its real headers and its real stream (ReqLLM streams
  through Finch, which `Req.Test` does not reach). `MishkaAutomation.Test.AI` builds on it.

      stand_in = AIStandIn.start!([{:text, "Hello there"}, :refusal, {:status, 429}])

  Each request takes the next turn of the script, and is told to the test that started it as
  `{:ai_stand_in, port, %{wire:, path:, headers:, body:}}` (`body` decoded), so a test waits on
  what the provider was sent. A request with no turn left answers 500. `add!/2` adds turns while
  the test runs.

  ## Turns

    * `{:text, text}` or `{:text, text, opts}`: an answer; `opts` `usage: %{in:, out:,
      cache_read:, cache_write:, reasoning:}`, `cost:` (the provider's own cost, in dollars, as a
      gateway sends it), `thinking:` (a thinking block before the text);
    * `{:transcript, text}` or `{:transcript, text, seconds: n}`: what a recording says and the
      seconds the provider bills, in OpenAI's documented shape (`usage` of the type `duration`).
      The request's `body` holds the fields of its form, the recording as
      `%{filename:, content_type:, data:}` under `"file"`;
    * `{:object, map}`: typed output, the JSON of `map` as the answer's text;
    * `{:tool_call, name, arguments}`: the model asks for one tool, and
      `{:tool_calls, [{name, arguments}, …]}` for several at once (`{:text, text}` first in the
      list writes a text before them, and `{:thinking, thought}` a signed thinking block on the
      Anthropic wire); each call's id is `toolu_stand_in_<n>_<i>` (Anthropic) or
      `call_stand_in_<n>_<i>` (OpenAI), `n` the number of messages the request sent and `i` the
      call's place, so a tool loop's calls never share an id and a replayed request gets the
      same ones;
    * `:refusal`: the model refuses (Anthropic's `refusal` stop reason, OpenAI's content filter);
    * `{:status, status}`, `{:status, status, headers}` or `{:status, status, headers, message}`:
      an error answer in the wire's shape, such as `{:status, 429, [{"retry-after", "7"}]}`;
    * `:closed`: the connection closes with no answer, and `{:broken, turn, events}` closes it after
      the first `events` server-sent events of `turn`'s stream (on the Messages wire 1 is the
      start with the prompt's tokens, 3 reaches the first word);
    * `{:served_by, model, turn}`: on the Messages wire, as JSON, what Anthropic's server-side
      fallback answers: the asked model refused, and `model` answered `turn`, with the `fallback`
      block and one entry for each in `usage.iterations`;
    * `{:hold, turn}`: the request waits, told to the test as `{:ai_stand_in_held, port, pid}`,
      until the test lets it go (`release/1`), then answers `turn`: calls a test holds in flight
      at once;
    * `{:hold_after, turn, events}`: the stream of `turn` stops after its first `events` server-sent
      events (counted as for `:broken`), told and let go as a `:hold`: a call a test cuts midway;
    * `{:by, fun}`: the turn `fun` gives for the request's decoded body: two calls sent at the same
      moment, each answered by what it asked;
    * `{:recorded, path}`: an answer recorded from a real provider, a fixture file of
      `test/fixtures/ai/` (`%{"status", "content_type", "retry_after", "body"}`, its keys,
      session ids and account ids cut out by `scrubbed/2`);
    * `{:forward, address, path}`: a recording run only (`MishkaAutomation.Test.AI.recording?/0`):
      the request goes on to the real provider at `address` with its own headers (the key among
      them, never written), and the answer is answered and written to the fixture `path`,
      scrubbed. Real calls stop for the rest of the run after a slow down or a usage limit, or
      once their cost passes the run's budget (`real_budget/1`): a stopped forward answers 402,
      which no call tries again.

  A stream sends its text a word at a time, then its usage.
  """

  alias MishkaAutomation.Test.Helpers.Http

  @json [{"content-type", "application/json"}]

  @typedoc "A running stand-in: its address and its port."
  @type t :: %{url: String.t(), port: :inet.port_number(), state: pid()}

  @doc "Starts a stand-in that answers `turns` in order, for the calling test."
  @spec start!([term()]) :: t()
  def start!(turns \\ []) when is_list(turns) do
    owner = self()

    state =
      ExUnit.Callbacks.start_supervised!(%{
        id: {__MODULE__, make_ref()},
        start: {Agent, :start_link, [fn -> turns end]}
      })

    port = Http.listen!(&answer(&1, state, owner))
    %{url: "http://localhost:#{port}", port: port, state: state}
  end

  @doc "Adds `turns` after the ones the stand-in still holds."
  @spec add!(t(), [term()]) :: :ok
  def add!(%{state: state}, turns) when is_list(turns), do: Agent.update(state, &(&1 ++ turns))

  defp answer(request, state, owner) do
    body = decoded(request.body, request.headers["content-type"])
    wire = wire(request.path)
    seen = %{wire: wire, path: request.path, headers: request.headers, body: body}
    send(owner, {:ai_stand_in, request.port, seen})

    state
    |> Agent.get_and_update(fn
      [turn | rest] -> {turn, rest}
      [] -> {nil, []}
    end)
    |> by(body)
    |> held(owner, request.port)
    |> case do
      {:forward, address, path} ->
        forwarded(address, path, wire, request)

      {:hold_after, turn, events} ->
        turn |> reply(wire, body) |> held_after(events, owner, request)

      turn ->
        reply(turn, wire, body)
    end
  end

  defp by({:by, fun}, body), do: fun.(body)
  defp by(turn, _body), do: turn

  defp held({:hold, turn}, owner, port) do
    wait(owner, port)
    turn
  end

  defp held(turn, _owner, _port), do: turn

  defp held_after({:chunked, status, headers, chunks}, events, owner, %{port: port}) do
    chunks =
      chunks
      |> Stream.with_index()
      |> Stream.each(fn {_chunk, index} -> if index == events, do: wait(owner, port) end)
      |> Stream.map(&elem(&1, 0))

    {:chunked, status, headers, chunks}
  end

  defp wait(owner, port) do
    send(owner, {:ai_stand_in_held, port, self()})

    receive do
      :ai_stand_in_release -> :ok
    end
  end

  @doc """
  Lets a request held by a `{:hold, turn}` go on (`pid`, from its
  `{:ai_stand_in_held, port, pid}` message): it answers its turn now.
  """
  @spec release(pid()) :: :ok
  def release(pid) do
    send(pid, :ai_stand_in_release)
    :ok
  end

  defp decoded("", _type), do: %{}

  defp decoded(body, "multipart/form-data;" <> given) do
    [_before, boundary] = String.split(given, "boundary=")

    body
    |> :binary.split("--" <> String.trim(boundary, ~s(")), [:global])
    |> Enum.flat_map(&field/1)
    |> Map.new()
  end

  defp decoded(body, _json) do
    case JSON.decode(body) do
      {:ok, decoded} -> decoded
      {:error, _not_json} -> %{}
    end
  end

  # One field of a form: its name and its value, a file with its own name and type.
  defp field(part) do
    with [head, value] <- :binary.split(part, "\r\n\r\n"),
         [_all, name] <- Regex.run(~r/ name="([^"]*)"/, head) do
      data = binary_part(value, 0, byte_size(value) - 2)

      case Regex.run(~r/filename="([^"]*)"/, head) do
        nil -> [{name, data}]
        [_all, file] -> [{name, %{filename: file, content_type: type(head), data: data}}]
      end
    else
      _border -> []
    end
  end

  defp type(head) do
    case Regex.run(~r/content-type: ([^\r\n]+)/i, head) do
      [_all, type] -> type
      nil -> nil
    end
  end

  defp wire(path) do
    cond do
      String.ends_with?(path, "/messages") -> :anthropic
      String.ends_with?(path, "/audio/transcriptions") -> :openai_audio
      true -> :openai_chat
    end
  end

  defp reply(nil, _wire, _body), do: {500, @json, ~s({"error":{"message":"No turn left."}})}
  defp reply({:status, status}, wire, body), do: reply({:status, status, []}, wire, body)

  defp reply({:status, status, headers}, wire, body),
    do: reply({:status, status, headers, said(status)}, wire, body)

  defp reply({:status, status, headers, message}, wire, _body),
    do: {status, @json ++ headers, JSON.encode!(error(wire, status, message))}

  # The test kit: the path is a recorded answer the test names.
  # sobelow_skip ["Traversal.FileModule"]
  defp reply({:recorded, path}, _wire, _body),
    do: path |> File.read!() |> JSON.decode!() |> replayed()

  defp reply(:closed, _wire, _body), do: :closed

  defp reply({:broken, turn, events}, wire, body) do
    {:chunked, status, headers, chunks} = reply(turn, wire, Map.put(body, "stream", true))
    {:broken, status, headers, Enum.take(chunks, events)}
  end

  defp reply({:tool_call, name, arguments}, wire, body),
    do: reply({:tool_calls, [{name, arguments}]}, wire, body)

  defp reply({:tool_calls, calls}, wire, body) when is_list(calls),
    do: body |> numbered(calls) |> reply(wire, body)

  defp reply(turn, wire, %{"stream" => true} = body),
    do:
      {:chunked, 200, [{"content-type", "text/event-stream"}], events(wire, turn, body["model"])}

  defp reply(turn, wire, body), do: {200, @json, JSON.encode!(message(wire, turn, body["model"]))}

  # Each call gets an id of its own, from the request's number of messages and its place.
  defp numbered(body, calls) do
    n = length(body["messages"] || [])

    calls
    |> Enum.with_index()
    |> Enum.map(fn
      {{kind, text}, _index} when kind in [:text, :thinking] -> {kind, text}
      {{name, arguments}, index} -> {:call, "stand_in_#{n}_#{index}", name, arguments}
    end)
    |> then(&{:called, &1})
  end

  ## Errors

  defp error(:anthropic, status, message),
    do: %{"type" => "error", "error" => %{"type" => error_type(status), "message" => message}}

  defp error(_openai, status, message),
    do: %{"error" => %{"type" => error_type(status), "message" => message}}

  defp error_type(429), do: "rate_limit_error"
  defp error_type(status) when status in [401, 403], do: "authentication_error"
  defp error_type(_status), do: "api_error"

  defp said(429), do: "Slow down."
  defp said(status) when status in [401, 403], do: "Invalid API key."
  defp said(_status), do: "The stand-in failed."

  ## A JSON answer

  defp message(:anthropic, {:served_by, served, turn}, model) do
    answer = message(:anthropic, turn, served)

    asked = %{
      "type" => "message",
      "model" => model,
      "input_tokens" => answer["usage"]["input_tokens"],
      "output_tokens" => 0,
      "cache_read_input_tokens" => 0,
      "cache_creation_input_tokens" => 0
    }

    block = %{
      "type" => "fallback",
      "from" => %{"model" => model},
      "to" => %{"model" => served},
      "trigger" => %{"type" => "refusal", "category" => "cyber"}
    }

    answered = Map.merge(answer["usage"], %{"type" => "fallback_message", "model" => served})

    answer
    |> Map.update!("content", &[block | &1])
    |> put_in(["usage", "iterations"], [asked, answered])
  end

  defp message(:anthropic, turn, model) do
    {blocks, stop} = blocks(turn)

    %{
      "id" => "msg_stand_in",
      "type" => "message",
      "role" => "assistant",
      "model" => model,
      "content" => blocks,
      "stop_reason" => stop,
      "stop_details" => stop_details(turn),
      "stop_sequence" => nil,
      "usage" => anthropic_usage(turn)
    }
  end

  defp message(:openai_chat, turn, model) do
    {message, finish} = openai_message(turn)

    %{
      "id" => "chatcmpl-stand-in",
      "object" => "chat.completion",
      "created" => 0,
      "model" => model,
      "choices" => [%{"index" => 0, "message" => message, "finish_reason" => finish}],
      "usage" => openai_usage(turn)
    }
  end

  defp message(:openai_audio, {:transcript, text}, model),
    do: message(:openai_audio, {:transcript, text, []}, model)

  defp message(:openai_audio, {:transcript, text, opts}, _model) do
    case opts[:seconds] do
      nil -> %{"text" => text}
      seconds -> %{"text" => text, "usage" => %{"type" => "duration", "seconds" => seconds}}
    end
  end

  defp blocks({:text, text}), do: blocks({:text, text, []})

  defp blocks({:text, text, opts}) do
    thinking =
      case opts[:thinking] do
        nil -> []
        thought -> [%{"type" => "thinking", "thinking" => thought, "signature" => "stand-in"}]
      end

    {thinking ++ [%{"type" => "text", "text" => text}], "end_turn"}
  end

  defp blocks({:object, map}),
    do: {[%{"type" => "text", "text" => JSON.encode!(map)}], "end_turn"}

  defp blocks({:called, calls}) do
    calls
    |> Enum.map(fn
      {:text, text} ->
        %{"type" => "text", "text" => text}

      {:thinking, thought} ->
        %{"type" => "thinking", "thinking" => thought, "signature" => "stand-in"}

      {:call, id, name, arguments} ->
        %{"type" => "tool_use", "id" => "toolu_" <> id, "name" => name, "input" => arguments}
    end)
    |> then(&{&1, "tool_use"})
  end

  defp blocks(:refusal), do: {[], "refusal"}

  defp stop_details(:refusal),
    do: %{
      "type" => "refusal",
      "category" => "cyber",
      "explanation" => "Declined by a classifier."
    }

  defp stop_details(_turn), do: nil

  defp openai_message({:text, text}), do: openai_message({:text, text, []})

  defp openai_message({:text, text, _opts}),
    do: {%{"role" => "assistant", "content" => text}, "stop"}

  defp openai_message({:object, map}),
    do: {%{"role" => "assistant", "content" => JSON.encode!(map)}, "stop"}

  defp openai_message({:called, calls}) do
    text =
      Enum.find_value(calls, fn
        {kind, text} when kind == :text -> text
        _call -> nil
      end)

    tool_calls =
      for {:call, id, name, arguments} <- calls,
          do: %{
            "id" => "call_" <> id,
            "type" => "function",
            "function" => %{"name" => name, "arguments" => JSON.encode!(arguments)}
          }

    {%{"role" => "assistant", "content" => text, "tool_calls" => tool_calls}, "tool_calls"}
  end

  defp openai_message(:refusal),
    do:
      {%{"role" => "assistant", "content" => nil, "refusal" => "I can't help with that."},
       "content_filter"}

  defp usage({:text, _text, opts}), do: Map.merge(%{in: 12, out: 5}, Map.new(opts[:usage] || %{}))
  defp usage(_turn), do: %{in: 12, out: 5}

  defp cost({:text, _text, opts}), do: opts[:cost]
  defp cost(_turn), do: nil

  defp anthropic_usage(turn) do
    usage = usage(turn)

    with_cost(
      %{
        "input_tokens" => usage.in,
        "output_tokens" => usage.out,
        "cache_read_input_tokens" => usage[:cache_read] || 0,
        "cache_creation_input_tokens" => usage[:cache_write] || 0
      },
      cost(turn)
    )
  end

  defp openai_usage(turn) do
    usage = usage(turn)
    prompt = usage.in + (usage[:cache_read] || 0)

    with_cost(
      %{
        "prompt_tokens" => prompt,
        "completion_tokens" => usage.out,
        "total_tokens" => prompt + usage.out,
        "prompt_tokens_details" => %{"cached_tokens" => usage[:cache_read] || 0},
        "completion_tokens_details" => %{"reasoning_tokens" => usage[:reasoning] || 0}
      },
      cost(turn)
    )
  end

  defp with_cost(usage, nil), do: usage
  defp with_cost(usage, cost), do: Map.put(usage, "cost", cost)

  ## A stream

  defp events(:anthropic, turn, model) do
    {blocks, stop} = blocks(turn)
    usage = anthropic_usage(turn)

    start = %{
      "type" => "message_start",
      "message" => %{
        "id" => "msg_stand_in",
        "type" => "message",
        "role" => "assistant",
        "model" => model,
        "content" => [],
        "stop_reason" => nil,
        "usage" => %{"input_tokens" => usage["input_tokens"], "output_tokens" => 0}
      }
    }

    finish = [
      %{
        "type" => "message_delta",
        "delta" => %{"stop_reason" => stop},
        "usage" => Map.delete(usage, "input_tokens")
      },
      %{"type" => "message_stop"}
    ]

    blocks
    |> Enum.with_index()
    |> Enum.flat_map(fn {block, index} -> block_events(block, index) end)
    |> then(&([start | &1] ++ finish))
    |> Enum.map(&"event: #{&1["type"]}\ndata: #{JSON.encode!(&1)}\n\n")
  end

  defp events(:openai_chat, turn, model) do
    {message, finish} = openai_message(turn)

    words =
      (message["content"] || "")
      |> pieces()
      |> Enum.map(&chunk(model, [%{"index" => 0, "delta" => %{"content" => &1}}]))

    calls =
      message
      |> Map.get("tool_calls", [])
      |> Enum.with_index(&Map.put(&1, "index", &2))
      |> Enum.map(&chunk(model, [%{"index" => 0, "delta" => %{"tool_calls" => [&1]}}]))

    [chunk(model, [%{"index" => 0, "delta" => %{"role" => "assistant"}}])]
    |> Kernel.++(words ++ calls)
    |> Kernel.++([
      chunk(model, [%{"index" => 0, "delta" => %{}, "finish_reason" => finish}]),
      model |> chunk([]) |> Map.put("usage", openai_usage(turn))
    ])
    |> Enum.map(&"data: #{JSON.encode!(&1)}\n\n")
    |> Kernel.++(["data: [DONE]\n\n"])
  end

  defp chunk(model, choices),
    do: %{
      "id" => "chatcmpl-stand-in",
      "object" => "chat.completion.chunk",
      "created" => 0,
      "model" => model,
      "choices" => choices
    }

  defp block_events(%{"type" => "text", "text" => text}, index) do
    deltas =
      text
      |> pieces()
      |> Enum.map(&delta(index, %{"type" => "text_delta", "text" => &1}))

    [block_start(index, %{"type" => "text", "text" => ""})] ++
      deltas ++ [%{"type" => "content_block_stop", "index" => index}]
  end

  defp block_events(%{"type" => "thinking"} = block, index),
    do: [
      block_start(index, %{"type" => "thinking", "thinking" => ""}),
      delta(index, %{"type" => "thinking_delta", "thinking" => block["thinking"]}),
      delta(index, %{"type" => "signature_delta", "signature" => block["signature"]}),
      %{"type" => "content_block_stop", "index" => index}
    ]

  defp block_events(%{"type" => "tool_use"} = block, index),
    do: [
      block_start(index, Map.put(block, "input", %{})),
      delta(index, %{"type" => "input_json_delta", "partial_json" => JSON.encode!(block["input"])}),
      %{"type" => "content_block_stop", "index" => index}
    ]

  defp block_start(index, block),
    do: %{"type" => "content_block_start", "index" => index, "content_block" => block}

  defp delta(index, delta),
    do: %{"type" => "content_block_delta", "index" => index, "delta" => delta}

  defp pieces(text), do: Regex.split(~r/(?<=\s)/, text, trim: true)

  ## Recorded answers

  defp replayed(%{"status" => status, "content_type" => type, "body" => body} = recorded) do
    headers =
      [{"content-type", type}] ++
        Enum.map(List.wrap(recorded["retry_after"]), &{"retry-after", &1})

    case String.starts_with?(type, "text/event-stream") do
      true ->
        {:chunked, status, headers,
         body |> String.split("\n\n", trim: true) |> Enum.map(&(&1 <> "\n\n"))}

      false ->
        {status, headers, body}
    end
  end

  @real {__MODULE__, :real}

  @doc """
  Sets the dollars the real calls of a recording run may cost together (they stop past it), and
  forgets what earlier runs spent.
  """
  @spec real_budget(number()) :: :ok
  def real_budget(dollars),
    do: :persistent_term.put(@real, %{budget: dollars, spent: 0.0, calls: 0, stopped: nil})

  @doc "The real calls of this run: `%{calls:, spent:, stopped:}` (`stopped` the reason, or nil)."
  @spec real_spent() :: map()
  def real_spent,
    do: :persistent_term.get(@real, %{budget: 0, spent: 0.0, calls: 0, stopped: nil})

  defp forwarded(address, path, wire, request) do
    case real_spent() do
      %{stopped: nil} = real ->
        forwarded(address, path, wire, request, real)

      %{stopped: why} ->
        {402, @json, JSON.encode!(%{"error" => %{"message" => "Real calls stopped: " <> why}})}
    end
  end

  # The test kit: the path is where the test keeps its recording.
  # sobelow_skip ["Traversal.FileModule"]
  defp forwarded(address, path, wire, request, real) do
    {:ok, response} =
      Req.post(upstream(address, request.path),
        headers: Map.drop(request.headers, ~w(host content-length connection accept-encoding)),
        body: request.body,
        decode_body: false,
        compressed: false,
        retry: false,
        receive_timeout: 120_000
      )

    recorded = %{
      "wire" => Atom.to_string(wire),
      "status" => response.status,
      "content_type" =>
        response |> Req.Response.get_header("content-type") |> List.first("application/json"),
      "retry_after" => response |> Req.Response.get_header("retry-after") |> List.first(),
      "body" => scrubbed(response.body, request.headers)
    }

    spent(real, response.status, recorded["body"])
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, JSON.encode!(recorded) <> "\n")
    replayed(recorded)
  end

  defp spent(real, status, body) do
    spent = real.spent + cost_of(body)

    stopped =
      cond do
        status == 429 -> "the provider asked to slow down or its usage limit was reached"
        spent > real.budget -> "the run's budget is spent"
        true -> nil
      end

    :persistent_term.put(@real, %{real | spent: spent, calls: real.calls + 1, stopped: stopped})
  end

  # What one real answer cost, as the provider reports it: OpenCode's `usage.cost` or its
  # `usage.opencode` block, Anthropic's tokens at its list prices (cache reads at a tenth).
  defp cost_of(body) do
    body
    |> String.split("\n")
    |> Enum.flat_map(fn line ->
      case line |> String.replace_prefix("data: ", "") |> JSON.decode() do
        {:ok, %{"usage" => usage}} -> [usage]
        {:ok, %{"message" => %{"usage" => usage}}} -> [usage]
        _other -> []
      end
    end)
    |> Enum.map(&dollars/1)
    |> Enum.max(fn -> 0.0 end)
  end

  defp dollars(%{"cost" => cost}) when is_number(cost), do: cost / 1
  defp dollars(%{"opencode" => %{"cost" => cost}}) when is_number(cost), do: cost / 1

  defp dollars(%{"opencode" => opencode}) when is_map(opencode),
    do: opencode |> Map.values() |> Enum.filter(&is_number/1) |> Enum.sum() |> Kernel./(1)

  # Opus prices (the dearest a recording run uses), a safe upper bound for any Claude model.
  defp dollars(%{"input_tokens" => input} = usage),
    do:
      (input * 4 + (usage["output_tokens"] || 0) * 20 +
         (usage["cache_creation_input_tokens"] || 0) * 5 +
         (usage["cache_read_input_tokens"] || 0) * 0.2) / 1_000_000

  defp dollars(_usage), do: 0.0

  # A Messages base names its root (`…/anthropic` + `/v1/messages`), a chat-completions base its
  # `/v1` (`…/openai/v1` + `/chat/completions`).
  defp upstream(address, path) do
    case String.ends_with?(address, "/v1") do
      true -> address <> String.replace_prefix(path, "/v1", "")
      false -> address <> path
    end
  end

  @doc """
  `body` with every secret of `headers` (the key, from `x-api-key` or `authorization`) replaced
  by `[key]`, every session id (a header whose name holds `session`) by `[session]`, and every
  account id (`wrk_…`, `org-…`, `acct_…`) by `[account]`: what a recorded fixture may keep.
  """
  @spec scrubbed(String.t(), map()) :: String.t()
  def scrubbed(body, headers) do
    bearer = headers |> Map.get("authorization", "") |> String.replace_prefix("Bearer ", "")

    secrets =
      Enum.reject([headers["x-api-key"], bearer], &(&1 in [nil, ""]))

    sessions =
      for {name, value} <- headers, String.contains?(name, "session"), value != "", do: value

    secrets
    |> Enum.reduce(body, &String.replace(&2, &1, "[key]"))
    |> then(
      &Enum.reduce(sessions, &1, fn session, acc -> String.replace(acc, session, "[session]") end)
    )
    |> String.replace(~r/\b(wrk|org|acct)[_-][A-Za-z0-9]{8,}\b/, "[account]")
  end
end
