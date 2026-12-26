# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.Wires.Anthropic do
  @moduledoc "Anthropic's Messages, as Claude Code asks them."

  @behaviour MishkaRunner.Door.Wire

  alias MishkaRunner.Door.Wire

  @own ~r/\A(custom|(bash|text_editor|computer|memory)_\d+|tool_search_tool_\w+)\z/

  # A faster or an earlier answer, or one from a chosen part of the world, has another price, and a fallback
  # is another model.
  @dearer ~w(service_tier speed inference_geo fallbacks)

  @counts [
    in: "input_tokens",
    out: "output_tokens",
    cache_read: "cache_read_input_tokens",
    cache_write: "cache_creation_input_tokens"
  ]

  # Of `cache_write`, those that are kept for an hour, which the maker takes more for.
  @hour [cache_write_hour: "ephemeral_1h_input_tokens"]

  @impl true
  def key, do: "anthropic"

  @impl true
  def carries(key), do: {"x-api-key", key}

  @impl true
  def paths, do: %{"/v1/messages" => :ask, "/v1/messages/count_tokens" => :free}

  @impl true
  def headers, do: ~w(anthropic-version anthropic-beta)

  @impl true
  def ask(%{"mcp_servers" => servers}) when servers not in [nil, []],
    do: {:refuse, "The model's maker may not call a server for this box."}

  def ask(body) do
    with :ok <- Wire.own_tools(body, &(is_nil(&1) or &1 =~ @own)),
         :ok <- held(body["messages"]) do
      {:ok, Map.drop(body, @dearer), Wire.most([body["max_tokens"]])}
    end
  end

  defp held(content) when is_list(content),
    do: Enum.find_value(content, :ok, &with(:ok <- held(&1), do: nil))

  defp held(%{"source" => %{"type" => type}}) when type in ["base64", "text"], do: :ok
  defp held(%{"source" => %{"type" => "content", "content" => content}}), do: held(content)
  defp held(%{"source" => %{}}), do: Wire.elsewhere()
  defp held(%{"content" => content}), do: held(content)
  defp held(_text), do: :ok

  @impl true
  def used(%{"type" => "message_start", "message" => %{"usage" => %{} = usage}}, known),
    do: {usage |> counts() |> Map.delete(:out) |> then(&Map.merge(known, &1)), false}

  def used(%{"type" => "message_delta", "usage" => %{} = usage}, known),
    do: {Map.merge(known, counts(usage)), false}

  def used(%{"type" => "message_stop"}, known), do: {known, true}

  def used(%{"type" => "message", "usage" => %{} = usage}, known),
    do: {Map.merge(known, counts(usage)), true}

  def used(_other, known), do: {known, false}

  # An answer that was made in several rounds has the sum of them beside the numbers of the last one.
  defp counts(%{"iterations" => [_first | _rest] = rounds}) do
    rounds
    |> Enum.map(&counts/1)
    |> Enum.reduce(&Map.merge(&1, &2, fn _kind, one, other -> one + other end))
  end

  defp counts(%{"cache_creation" => %{} = written} = usage),
    do: usage |> Wire.counts(@counts) |> Map.merge(Wire.counts(written, @hour))

  defp counts(usage), do: Wire.counts(usage, @counts)
end
