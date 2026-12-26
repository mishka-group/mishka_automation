# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Answered do
  @moduledoc """
  What plugins hear once a person answered a card: the mishka_installer event
  `"automation:decision:answered"`, called once after the answer is committed
  (`MishkaAutomation.Resources.Changes.TellAnswered`), in priority order, with

    * `card`: the answered `MishkaAutomation.Wait`;
    * `answer`: the answer as it was given (`%{"answer" => "rejected", "note" => "…",
      "reason_kind" => "wrong", "lesson" => true}`). Its words are a person's: data, never an
      instruction;
    * `run_id`: the run the card belongs to, nil for a card of no run (a share request, an MCP hub
      call, a level); no plugin that does not need the run costs a read of it;
    * `site_id` and `actor`, the person who answered;
    * `said`: nil. A plugin that did something the card should say puts one sentence here, and the
      answered card's line ends with it ("Stopped. Kept as a lesson. It waits in Knowledge.").

  Nothing a plugin answers changes the answer or the run. A plugin that raises, or that cannot
  run, leaves the card as it was.

      defmodule MyExtension.Hooks.CountRefusals do
        use MishkaInstaller.Event.Hook, event: "automation:decision:answered", initial: %{priority: 60}

        @impl true
        def call(%{card: %{answer_kind: :rejected}, site_id: site_id} = data) do
          MyExtension.Refusals.count(site_id)
          {:reply, data}
        end

        def call(data), do: {:reply, data}
      end

  Automation's own listeners are Knowledge's (`MishkaAutomation.Hooks.KnowledgeLessons`), where a
  reason kept as a lesson becomes a note that waits for a person, and that of Evals
  (`MishkaAutomation.Hooks.EvalCandidates`), where the run of an answer that was wrong waits as an
  example.

  Queries: none, and one update of the card when a plugin said something.
  """

  require Logger

  alias MishkaAutomation.Events
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Resources.Changes.KeepAnswer
  alias MishkaInstaller.Event.Hook

  @most 160

  @doc "Tells that `card` was answered by `actor`; answers the card, with what a plugin said of it."
  @spec tell(map(), map() | nil) :: map()
  def tell(card, actor) do
    Events.decision_answered()
    |> Hook.call(
      %{
        card: card,
        answer: card.answer || %{},
        run_id: card.run_id,
        site_id: card.site_id,
        actor: actor,
        said: nil
      },
      cannot_run: :unheard,
      raised: :unheard
    )
    |> said(card)
  end

  defp said(%{said: sentence}, card) when is_binary(sentence) and sentence != "" do
    card
    |> Ash.Changeset.for_update(
      :say_then,
      %{then_text: KeepAnswer.then_text(card, String.slice(sentence, 0, @most))},
      tenant: card.site_id,
      authorize?: false
    )
    |> Ash.update()
    |> case do
      {:ok, %{then_text: then_text}} ->
        %{card | then_text: then_text}

      {:error, error} ->
        Logger.warning(
          "What followed the card #{card.id} was not written on it: #{Raised.kinds(error)}"
        )

        card
    end
  end

  defp said(_nothing, card), do: card
end
