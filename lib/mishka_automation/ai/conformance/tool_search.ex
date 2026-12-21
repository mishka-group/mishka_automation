# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.ToolSearch do
  @moduledoc """
  The check `tool_search`, for a model with tool search: its tools are deferred behind the
  provider's search tool (`tool_search_after` 1, so both of
  `MishkaAutomation.AI.Conformance.ToolCall.tools/0` wait), and it still finds `get_weather` and
  asks for it.
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "tool_search",
    label: "Tool search",
    summary: "It finds the tool it needs among tools it was not shown yet.",
    order: 70

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Conformance
  alias MishkaAutomation.AI.Conformance.ToolCall

  @impl true
  def applies?(%{abilities: abilities}), do: Map.get(abilities, :tool_search) == true

  @impl true
  def run(ctx),
    do:
      ctx
      |> Conformance.ask(:text, "What is the weather in Paris now? Find the tool and use it.", %{
        tools: ToolCall.tools(),
        tool_search_after: 1,
        max_tokens: 64
      })
      |> Conformance.judged(&judge/1)

  defp judge(answer) do
    case ToolCall.weather?(answer) do
      true ->
        {:passed, plain("default", gettext_noop("It found the tool through tool search."), [])}

      false ->
        {:failed,
         plain("default", gettext_noop("It did not find the tool through tool search."), [])}
    end
  end

  @impl true
  def stand_in(_model), do: [{:tool_call, "get_weather", %{"city" => "Paris"}}]
end
