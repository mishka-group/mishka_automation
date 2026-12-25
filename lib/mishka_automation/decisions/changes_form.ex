# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.ChangesForm do
  @moduledoc """
  "Ask for changes" on the Decisions page (#30): one gervaz form over a resource with no table,
  what should change, whether the answer was wrong or only too early, the earlier step of the run to send it back to, and whether the words are
  kept as a lesson (`"lesson"` on the answer, on by default).

  The page opens it with `card_id`, `steps` (the card's steps it may go back to, each
  `%{"id", "name"}`) and `back_to` (the first of them) in its `defaults`. Saving reads the card again as the person
  (`MishkaAutomation.Decisions.CardForm.card/2`) and answers it `changes` through the wait's
  `:answer`; a refusal is drawn under its field and nothing is answered. The saved record carries
  the card's id and its run's, for the page's toast.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :card_changes
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :card_id, :hidden

        field :note, :textarea do
          required true
          max_length 2000

          ui do
            rows 3
            label fn -> dgettext("mishka_gervaz", "What should change?") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The title promises too much. Make it plain.")
            end

            description fn ->
              dgettext("mishka_gervaz", "The step reads this as part of its input.")
            end
          end
        end

        field :reason_kind, :segmented do
          options &MishkaAutomation.Decisions.ChangesForm.reasons/0

          ui do
            label fn -> dgettext("mishka_gervaz", "What was it? (optional)") end
          end
        end

        field :back_to, :select do
          options &MishkaAutomation.Decisions.ChangesForm.steps/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Send it back to") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A workflow allows at most {$n} rounds of changes. After that it asks you to decide.",
                n: MishkaAutomation.Settings.Defaults.get().loops.default
              )
            end
          end
        end

        field :keep_lesson, :toggle do
          visible fn state -> state.defaults[:lesson?] != false end

          ui do
            label fn -> dgettext("mishka_gervaz", "Keep this as a lesson") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Its reason waits in Knowledge, and a person approves it before a step reads it."
              )
            end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:card_id, :note, :reason_kind, :back_to, :keep_lesson]
      manual MishkaAutomation.Decisions.ChangesForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :card_id, :string, public?: true
    attribute :note, :string, public?: true, constraints: [max_length: 2000]
    attribute :reason_kind, :string, public?: true
    attribute :back_to, :string, public?: true
    attribute :keep_lesson, :boolean, public?: true, default: true
    attribute :run_id, :uuid, public?: true
  end

  @doc "Whether the answer was wrong, which makes an example of its run (#331), or fine but too early."
  @spec reasons() :: [{String.t(), String.t()}]
  def reasons,
    do: [
      {dgettext("mishka_gervaz", "The answer was wrong"), "wrong"},
      {dgettext("mishka_gervaz", "Fine, but not now"), "not_now"}
    ]

  @doc "The steps the form's `defaults` name (`steps`) as choices, by name."
  @spec steps(map()) :: [{String.t(), String.t()}]
  def steps(state) do
    for %{"id" => id} = step <- Map.get(state.defaults || %{}, :steps) || [],
        do: {to_string(step["name"] || id), id}
  end
end

defmodule MishkaAutomation.Decisions.ChangesForm.Save do
  @moduledoc """
  Answers the card of `MishkaAutomation.Decisions.ChangesForm` `changes`, with the step to go back
  to and the words, as the person on the page.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Decisions.{Card, CardForm, ChangesForm}

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    card_id = Ash.Changeset.get_attribute(changeset, :card_id)

    with {:ok, card} <- CardForm.card(card_id, actor),
         answer = answer(changeset, card),
         {:ok, done} <-
           MishkaAutomation.Scope.update(
             card,
             :answer,
             %{answer: answer},
             CardForm.answering(actor, card)
           ) do
      {:ok,
       struct(ChangesForm, %{id: Ash.UUID.generate(), card_id: done.id, run_id: done.run_id})}
    else
      {:error, error} -> {:error, CardForm.refused(error, ChangesForm)}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp answer(changeset, card),
    do: %{
      "answer" => "changes",
      "back_to" => Ash.Changeset.get_attribute(changeset, :back_to),
      "reason_kind" => Ash.Changeset.get_attribute(changeset, :reason_kind),
      "note" => Ash.Changeset.get_attribute(changeset, :note) || "",
      "lesson" =>
        Card.lesson?(card) and Ash.Changeset.get_attribute(changeset, :keep_lesson) != false
    }
end
