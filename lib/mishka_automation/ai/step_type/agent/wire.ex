# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.Wire do
  @moduledoc """
  The ReqLLM module an agent's tool loop sends its model calls through (`AshAi.ToolLoop`'s
  `req_llm`): each call is a `MishkaAutomation.AI.Call.turn/2`, so it gets everything a call of
  Automation gets (the job's model and its fallback, the budget gate and the other plugins, the
  site's keys, one usage row by its turn's key, the telemetry), and the loop builds the
  assistant's message from the very chunks the provider streamed.

  The loop's options carry the request (`mishka_request`, the step's `MishkaAutomation.AI.Step.request/5`
  with its `turn`) and what hears the text as it arrives (`mishka_on_chunk`); the loop's
  messages become the request's `context` and its tools the request's `tools`. The call's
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
  # TODO: a fallback on another wire is rebuilt by the loop model's builder (#274).
  def stream_text(model, messages, opts) do
    {request, opts} = Keyword.pop!(opts, :mishka_request)
    {on_chunk, opts} = Keyword.pop(opts, :mishka_on_chunk)

    request
    |> Map.merge(%{
      context: Enum.reject(messages, &(&1.role == :system)),
      tools: Keyword.get(opts, :tools, [])
    })
    |> Call.turn(on_chunk: on_chunk)
    |> kept()
    |> streamed(model, messages)
  end

  @doc """
  What the loop's last model call answered, once: `{:ok, answer}`, `{:refused, sentence}`,
  `{:snooze, seconds}` or `{:error, sentence}`; nil when it made none.
  """
  @spec answered() :: Call.result() | nil
  def answered, do: Process.delete(@answered)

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
