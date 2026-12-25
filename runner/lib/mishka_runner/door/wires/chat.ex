# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.Wires.Chat do
  @moduledoc "Chat completions, as OpenCode asks the many makers and gateways that speak them."

  @behaviour MishkaRunner.Door.Wire

  alias MishkaRunner.Door.Wire

  # Every gateway has words of its own, which may search, ask another model or cost more than the price says.
  # So only what is known goes on. A machine that needs another word adds a wire.
  @known ~w(model messages tools tool_choice parallel_tool_calls stream stream_options) ++
           ~w(max_tokens max_completion_tokens temperature top_p top_k min_p stop seed) ++
           ~w(frequency_penalty presence_penalty repetition_penalty logit_bias logprobs top_logprobs) ++
           ~w(response_format reasoning reasoning_effort thinking enable_thinking verbosity) ++
           ~w(prompt_cache_key user)

  @impl true
  def key, do: "openai_chat"

  @impl true
  def carries(key), do: {"authorization", "Bearer " <> key}

  @impl true
  def paths, do: %{"/chat/completions" => :ask}

  @impl true
  def headers, do: []

  @impl true
  def ask(body) do
    with :ok <- Wire.own_tools(body, &(&1 in ["function", "custom"])),
         :ok <- held(body["messages"]) do
      asked = body |> Map.take(@known) |> counted()
      {:ok, asked, Wire.most([body["max_completion_tokens"], body["max_tokens"]])}
    end
  end

  # A stream says what it used only when it is asked to.
  defp counted(%{"stream" => true} = body) do
    options = if is_map(body["stream_options"]), do: body["stream_options"], else: %{}
    Map.put(body, "stream_options", Map.put(options, "include_usage", true))
  end

  defp counted(body), do: body

  defp held(messages) when is_list(messages),
    do: Enum.find_value(messages, :ok, &with(:ok <- held(&1), do: nil))

  defp held(%{"content" => content}), do: held(content)
  defp held(%{"image_url" => %{"url" => "data:" <> _picture}}), do: :ok
  defp held(%{"image_url" => _address}), do: Wire.elsewhere()
  defp held(%{"video_url" => _address}), do: Wire.elsewhere()
  defp held(%{"file" => %{"file_data" => "data:" <> _file}}), do: :ok
  defp held(%{"file" => _number_or_address}), do: Wire.elsewhere()
  defp held(_text), do: :ok

  # A gateway may tell the sum so far with each part, so only the end of the stream is the end.
  @impl true
  def used(%{"usage" => %{} = usage} = said, known),
    do: {Map.merge(known, counts(usage)), said["object"] == "chat.completion"}

  def used(_other, known), do: {known, false}

  # What was cached is counted in `prompt_tokens` too.
  defp counts(usage) do
    details = usage["prompt_tokens_details"] || %{}
    known = Wire.counts(usage, in: "prompt_tokens", out: "completion_tokens")

    cached =
      Map.merge(
        Wire.counts(usage, cache_read: "prompt_cache_hit_tokens"),
        Wire.counts(details, cache_read: "cached_tokens", cache_write: "cache_write_tokens")
      )

    known = Map.merge(known, cached)
    held = cached |> Map.values() |> Enum.sum()
    if known[:in], do: %{known | in: max(known.in - held, 0)}, else: known
  end
end
