# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.Wires.Responses do
  @moduledoc "OpenAI's Responses, as Codex asks them."

  @behaviour MishkaRunner.Door.Wire

  alias MishkaRunner.Door.Wire

  @own ~w(function custom local_shell apply_patch namespace tool_search)

  # Another tier has another price, a kept prompt may name another model or tools of the maker, and an
  # answer made in the background would not say here what it used.
  @dearer ~w(service_tier prompt background)

  @impl true
  def key, do: "openai_responses"

  @impl true
  def carries(key), do: {"authorization", "Bearer " <> key}

  @impl true
  def paths, do: %{"/v1/responses" => :ask}

  @impl true
  def headers, do: ~w(openai-beta session_id conversation_id)

  @impl true
  def ask(body) do
    with :ok <- own(body),
         :ok <- held(body["input"]) do
      {:ok, Map.drop(body, @dearer), Wire.most([body["max_output_tokens"]])}
    end
  end

  defp own(body), do: Wire.own_tools(body, &(&1 in @own))

  defp held(items) when is_list(items),
    do: Enum.find_value(items, :ok, &with(:ok <- held(&1), do: nil))

  defp held(%{"tools" => _more} = item), do: own(item)

  defp held(%{"image_url" => url}) when is_binary(url),
    do: if(String.starts_with?(url, "data:"), do: :ok, else: Wire.elsewhere())

  defp held(%{"file_url" => url}) when is_binary(url), do: Wire.elsewhere()
  defp held(%{"file_id" => id}) when is_binary(id), do: Wire.elsewhere()
  defp held(%{"content" => content}), do: held(content)
  defp held(%{"output" => output}), do: held(output)
  defp held(_text), do: :ok

  @impl true
  def used(%{"type" => "response." <> ended, "response" => %{"usage" => %{} = usage}}, known)
      when ended in ~w(completed incomplete failed),
      do: {Map.merge(known, counts(usage)), true}

  def used(%{"object" => "response", "usage" => %{} = usage}, known),
    do: {Map.merge(known, counts(usage)), true}

  def used(_other, known), do: {known, false}

  # What was cached is counted in `input_tokens` too.
  defp counts(usage) do
    details = usage["input_tokens_details"] || %{}

    known =
      Map.merge(
        Wire.counts(usage, in: "input_tokens", out: "output_tokens"),
        Wire.counts(details, cache_read: "cached_tokens", cache_write: "cache_write_tokens")
      )

    cached = Map.get(known, :cache_read, 0) + Map.get(known, :cache_write, 0)
    if known[:in], do: %{known | in: max(known.in - cached, 0)}, else: known
  end
end
