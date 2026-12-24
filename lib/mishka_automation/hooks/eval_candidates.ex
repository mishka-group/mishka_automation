# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.EvalCandidates do
  @moduledoc """
  A card's answer as an example that waits (#331): on `"automation:decision:answered"`
  (`MishkaAutomation.Decisions.Answered`), a run a person refused or sent back because the answer was
  wrong waits on its workflow's suite for a person to confirm it, and so does one approval in five
  (`MishkaAutomation.Evals.Source.Answers`). The reason is the one on the card, never asked again. The
  card says so after what else was kept of the answer. Decisions knows nothing of Evals: stop this hook
  and an answer is an answer, no more.
  """
  use MishkaInstaller.Event.Hook,
    event: "automation:decision:answered",
    initial: %{priority: 60}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Candidates

  @impl true
  def call(%{card: card, answer: answer} = data) do
    case Candidates.of_answer(card, answer) do
      :ok -> {:reply, %{data | said: said(data.said, card)}}
      :none -> {:reply, data}
    end
  end

  # The random pick is not said: a person who knew of it might answer differently.
  defp said(said, %{answer_kind: :approved}), do: said
  defp said(nil, _card), do: gettext("It waits on Evals as an example")
  defp said(said, _card), do: gettext("{$said}, and on Evals as an example", said: said)
end
