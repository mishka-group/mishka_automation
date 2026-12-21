# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.PromptCache do
  @moduledoc """
  The check `prompt_cache`, for a model with the prompt cache: two calls with one long stable
  system prompt (over the 4096 tokens the dearest Claude models cache at least), and the second
  reads it from the cache. A cache already warm from an earlier test counts too.
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "prompt_cache",
    label: "Prompt cache",
    summary: "A second call with the same long start reads it from the cache.",
    order: 60

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Conformance

  @system Enum.map_join(1..240, "\n", fn n ->
            "Rule #{n}: answer in one short word, stay polite, and never repeat the question."
          end)

  @impl true
  def applies?(%{abilities: abilities}), do: Map.get(abilities, :prompt_cache) == true

  @impl true
  def run(ctx) do
    ask = fn ->
      Conformance.ask(ctx, :text, "Reply with the single word: ready", %{system: @system})
    end

    ask.()
    |> Conformance.judged(fn _first -> Conformance.judged(ask.(), &judge/1) end)
  end

  defp judge(%{cache: %{read: read}}) when read > 0,
    do:
      {:passed,
       plain(
         "default",
         gettext_noop("The second call read {$tokens} tokens from the prompt cache."),
         tokens: read
       )}

  defp judge(_answer),
    do:
      {:failed,
       plain("default", gettext_noop("The second call read nothing from the prompt cache."), [])}

  @impl true
  def stand_in(_model),
    do: [
      {:text, "ready", usage: %{cache_write: 4800}},
      {:text, "ready", usage: %{cache_read: 4800}}
    ]
end
