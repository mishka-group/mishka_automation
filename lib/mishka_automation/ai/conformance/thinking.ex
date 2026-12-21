# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.Thinking do
  @moduledoc """
  The check `thinking`, for a model that thinks: it answers with its thinking set by effort
  (`medium`), which `MishkaAutomation.AI.Call` sends as adaptive thinking with
  `output_config.effort`, never a thinking budget. The provider taking the effort and answering is
  the pass; an answer cut at `max_tokens` by its thinking still passes.
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "thinking",
    label: "Thinking set by effort",
    summary: "It thinks as long as the job's effort says.",
    order: 50

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Conformance

  @impl true
  def applies?(%{abilities: abilities}), do: Map.get(abilities, :thinking) == true

  @impl true
  def run(ctx),
    do:
      ctx
      |> Conformance.ask(:text, "What is 17 times 3? Reply with the number only.", %{
        effort: :medium
      })
      |> Conformance.judged(&judge/1)

  defp judge(%{usage: usage}),
    do:
      {:passed,
       plain(
         "default",
         gettext_noop("It answered with its thinking set by effort ({$tokens} thinking tokens)."),
         tokens: Map.get(usage, :reasoning, 0)
       )}

  @impl true
  def stand_in(_model), do: [{:text, "51", thinking: "17 times 3 is 51.", usage: %{reasoning: 6}}]
end
