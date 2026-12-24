# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Source.Answers do
  @moduledoc """
  What people answered on a workflow's cards, for its eval suite (`workflow.answers`, a
  `MishkaAutomation.Evals.Source`, #331). A card's answer makes its run a candidate:

    * a refusal, or a request for changes, whose reason is that the answer was wrong ("It is wrong", "It
      should not do this"). One that says "Not now" says nothing of the answer and makes none;
    * an approval that falls in the random pick: one in five, at most five a week for a workflow, marked
      `:picked`. An approval says nothing by itself, since most cards are approved, so its reader is asked
      what makes the answer good.

  `of_card/2` decides for the card just answered (`MishkaAutomation.Hooks.EvalCandidates`), and
  `candidates/1` finds the refusals of before when a person asks to read the runs.
  """

  use MishkaAutomation.Evals.Source,
    key: "workflow.answers",
    label: "Answers on cards",
    summary: "Runs a person refused or sent back, and a few of the approved ones.",
    subjects: ["workflow.steps"]

  require Ash.Query

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.{EvalCandidate, Wait}

  @wrong [:wrong, :should_not]
  @newest 20
  @one_in 5
  @a_week 5

  @impl true
  def candidates(%{workflow_id: nil}), do: {:ok, []}

  def candidates(suite) do
    cards =
      Wait
      |> Ash.Query.filter(
        run.workflow_id == ^suite.workflow_id and not run.sandbox and
          answer_kind in [:rejected, :changes] and reason_kind in ^@wrong
      )
      |> Ash.Query.sort(answered_at: :desc)
      |> Ash.Query.limit(@newest)
      |> Ash.read!(tenant: suite.site_id, authorize?: false)

    {:ok, for(card <- cards, candidate = refused(card, card.answer || %{}), do: candidate)}
  end

  @doc "The candidate the `answer` of `card` would make, nil for none. No query: `room?/1` says whether the week's picks are full."
  @spec of_card(map(), map()) :: map() | nil
  def of_card(card, answer) do
    case Card.lesson?(card) and card.answer_kind do
      :approved -> picked(card)
      kind when kind in [:rejected, :changes] -> refused(card, answer)
      _other -> nil
    end
  end

  defp refused(%{reason_kind: reason, answer_kind: kind} = card, answer) when reason in @wrong,
    do: %{
      run_id: card.run_id,
      card_id: card.id,
      why: kind,
      lesson: answer["lesson"] == true
    }

  defp refused(_card, _answer), do: nil

  defp picked(card) do
    if in_pick?(card.id),
      do: %{run_id: card.run_id, card_id: card.id, why: :picked, lesson: false}
  end

  @doc "Whether the card `id` falls in the random pick, one in five."
  @spec in_pick?(String.t()) :: boolean()
  def in_pick?(id), do: :erlang.phash2(id, @one_in) == 0

  @doc "Whether `suite` may take `candidate`: a picked one while the week has fewer than five. One count for a picked one."
  @spec room?(struct(), map()) :: boolean()
  def room?(suite, %{why: :picked}) do
    picked =
      EvalCandidate
      |> Ash.Query.filter(suite_id == ^suite.id and why == :picked and inserted_at > ago(7, :day))
      |> Ash.count!(tenant: suite.site_id, authorize?: false)

    picked < @a_week
  end

  def room?(_suite, _candidate), do: true
end
