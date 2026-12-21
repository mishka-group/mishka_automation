# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.ToolCall do
  @moduledoc """
  The check `tool_call`, for a model with tool calls: offered one tool (`get_weather`, a city), it
  asks for it with arguments that fit the tool's parameters. The call never runs a tool: the
  answer names the call (`MishkaAutomation.AI.Call`).
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "tool_call",
    label: "A tool call",
    summary: "It asks for a tool with the right arguments.",
    order: 40

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Conformance

  @impl true
  def applies?(%{abilities: abilities}), do: Map.get(abilities, :tools) == true

  @impl true
  def run(ctx),
    do:
      ctx
      |> Conformance.ask(:text, "What is the weather in Paris now? Use the tool.", %{
        tools: tools(),
        max_tokens: 64
      })
      |> Conformance.judged(&judge/1)

  @doc """
  The tools the checks `tool_call` and `tool_search` offer: `get_weather` and `get_time`, each
  taking a `city`. A check never runs them.
  """
  @spec tools() :: [ReqLLM.Tool.t()]
  def tools,
    do: [
      tool("get_weather", "Tells the weather in a city now."),
      tool("get_time", "Tells the time of day in a city now.")
    ]

  defp tool(name, description),
    do:
      ReqLLM.Tool.new!(
        name: name,
        description: description,
        parameter_schema: [city: [type: :string, required: true, doc: "The city's name."]],
        callback: fn _args -> {:ok, "never run"} end
      )

  @doc "Whether `answer` asks for `get_weather` in Paris, as the checks with tools expect."
  @spec weather?(map()) :: boolean()
  def weather?(%{tool_calls: calls}),
    do: Enum.any?(calls, &(&1.name == "get_weather" and paris?(&1.arguments)))

  defp paris?(arguments) when is_map(arguments),
    do:
      arguments
      |> Map.new(fn {name, value} -> {to_string(name), value} end)
      |> Map.get("city", "")
      |> to_string()
      |> String.downcase()
      |> String.contains?("paris")

  defp paris?(_arguments), do: false

  defp judge(answer) do
    case weather?(answer) do
      true ->
        {:passed,
         plain("default", gettext_noop("It asked for the tool with the right arguments."), [])}

      false ->
        {:failed, plain("default", gettext_noop("It did not ask for the tool."), [])}
    end
  end

  @impl true
  def stand_in(_model), do: [{:tool_call, "get_weather", %{"city" => "Paris"}}]
end
