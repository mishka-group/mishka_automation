# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.Wire do
  @moduledoc """
  The ReqLLM module an agent's tool loop sends its model calls through (`AshAi.ToolLoop`'s
  `req_llm`): each call is a `MishkaAutomation.AI.Call.turn/2`, so it gets everything a call of
  Automation gets (the job's model and its fallback, the budget gate and the other plugins, the
  site's keys, one usage row by its turn's key, the telemetry), and the loop reads the very
  chunks the provider streamed.

  The loop builds the assistant's message with the builder of the model it was given, the job's.
  When the job's fallback answered on another wire (OpenAI's after Anthropic's), that builder is
  the wrong one: an Anthropic answer loses the order of its signed blocks, which the next round's
  request must send back unchanged, and an OpenAI one gains an empty text. `rebuilt/2` puts the message of the model
  that answered in its place before the turn is kept.

  The loop's options carry the request (`mishka_request`, the step's `MishkaAutomation.AI.Step.request/5`
  with its `turn`), what hears the text as it arrives (`mishka_on_chunk`) and what hears that the model is asked
  (`mishka_on_asked`); the loop's
  messages become the request's `context` and its tools the request's `tools`, but for those named
  in `mishka_hidden`, which the loop knows and the model is not told of. The call's
  answer is kept for the step (`answered/0`), with its usage, model and fallback; a call that
  did not answer is kept too, so the step tells a refusal, a provider that asked to wait and a
  held call apart.
  """

  alias MishkaAutomation.AI.Call
  alias ReqLLM.StreamResponse
  alias ReqLLM.StreamResponse.MetadataHandle

  @answered {__MODULE__, :answered}

  @doc "Sends one model call of the loop (`ReqLLM.stream_text/3`'s shape)."
  @spec stream_text(term(), [ReqLLM.Message.t()], keyword()) ::
          {:ok, StreamResponse.t()} | {:error, term()}
  def stream_text(model, messages, opts) do
    {request, opts} = Keyword.pop!(opts, :mishka_request)
    {on_chunk, opts} = Keyword.pop(opts, :mishka_on_chunk)
    {on_asked, opts} = Keyword.pop(opts, :mishka_on_asked)
    {hidden, opts} = Keyword.pop(opts, :mishka_hidden, [])

    request
    |> Map.merge(%{
      context: Enum.reject(messages, &(&1.role == :system)),
      tools: opts |> Keyword.get(:tools, []) |> Enum.reject(&(&1.name in hidden))
    })
    |> Call.turn(on_chunk: on_chunk, on_asked: on_asked)
    |> kept()
    |> streamed(model, messages)
  end

  @doc """
  What the loop's last model call answered, once: `{:ok, answer}`, `{:refused, sentence}`,
  `{:snooze, seconds}`, `{:held, hold}` or `{:error, sentence}`; nil when it made none.
  """
  @spec answered() :: Call.result() | nil
  def answered, do: Process.delete(@answered)

  @doc "What `answered/0` will answer, still kept: a turn is saved before its tools run."
  @spec heard() :: Call.result() | nil
  def heard, do: Process.get(@answered)

  @doc """
  `messages`, the ones the loop added in a piece, with the assistant's as the model that answered
  (`answered/0`) builds it. Its tool calls stay the ones the loop kept, by their ids; a provider
  that gives its calls no id leaves the loop's own. A piece that made no model call (it ran the
  tools of a turn kept before) keeps them as they are.
  """
  @spec rebuilt([ReqLLM.Message.t()], Call.result() | nil) :: [ReqLLM.Message.t()]
  def rebuilt(messages, {:ok, %{replay: %{message: %ReqLLM.Message{} = own}}}) do
    Enum.map(messages, fn
      %{role: :assistant, tool_calls: calls} -> %{own | tool_calls: calls(own.tool_calls, calls)}
      other -> other
    end)
  end

  def rebuilt(messages, _answered), do: messages

  defp calls([_one | _more] = own, [_first | _rest] = looped) do
    ids = MapSet.new(looped, & &1.id)
    kept = Enum.filter(own, &MapSet.member?(ids, &1.id))
    if length(kept) == length(looped), do: kept, else: looped
  end

  defp calls(_own, looped), do: looped

  defp kept(result) do
    Process.put(@answered, result)
    result
  end

  defp streamed({:ok, %{replay: %{chunks: chunks, metadata: metadata}}}, model, messages) do
    {:ok, handle} = MetadataHandle.start_link(fn -> metadata end)

    {:ok,
     %StreamResponse{
       stream: chunks,
       metadata_handle: handle,
       cancel: fn -> :ok end,
       model: model,
       context: ReqLLM.Context.new(messages)
     }}
  end

  defp streamed(other, _model, _messages), do: {:error, other}
end
