# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.RejectForm do
  @moduledoc """
  "Reject this card" on the Decisions page (#30): one gervaz form over a resource with no table,
  why (a card per kind of reason, `MishkaAutomationWeb.Decisions.Parts.reasons/0`), the words and
  whether the refusal is kept as a lesson (`"lesson"` on the answer, on by default).

  The page opens it with `card_id` in its `defaults`, and `lesson?: false` for a card whose refusal
  is never a lesson (`MishkaAutomation.Decisions.Card.lesson?/1`, a cap's), which hides that
  switch. Saving reads the card again as the person
  (`MishkaAutomation.Decisions.CardForm.card/2`) and answers it `rejected` through the wait's
  `:answer`; a refusal ("A refusal needs a reason") is drawn under its field and nothing is
  answered. The saved record carries the card's id and its run's, for the page's toast.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :card_reject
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

        field :reason_kind, :choice_cards do
          default "wrong"
          options &MishkaAutomation.Decisions.RejectForm.reasons/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end
            class "grid grid-cols-1 gap-[9px] sm:grid-cols-2"
          end
        end

        field :note, :textarea do
          required true
          max_length 2000

          ui do
            rows 3
            label fn -> dgettext("mishka_gervaz", "In your words") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "The refund is right, but the customer already got a replacement."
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
                "It is proposed in Checks and learning, and a person approves it before it is used."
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
      accept [:card_id, :reason_kind, :note, :keep_lesson]
      manual MishkaAutomation.Decisions.RejectForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :card_id, :string, public?: true
    attribute :reason_kind, :string, public?: true
    attribute :note, :string, public?: true, constraints: [max_length: 2000]
    attribute :keep_lesson, :boolean, public?: true, default: true
    attribute :run_id, :uuid, public?: true
  end

  @doc "The kinds of reason, each a card with its sentence."
  @spec reasons() :: [keyword()]
  def reasons do
    for {key, word, sentence} <- MishkaAutomationWeb.Decisions.Parts.reasons(),
        do: [label: word, value: key, description: sentence]
  end
end

defmodule MishkaAutomation.Decisions.RejectForm.Save do
  @moduledoc """
  Answers the card of `MishkaAutomation.Decisions.RejectForm` `rejected`, with its reason and
  words, as the person on the page.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Decisions.{Card, CardForm, RejectForm}

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    card_id = Ash.Changeset.get_attribute(changeset, :card_id)

    with {:ok, card} <- CardForm.card(card_id, actor),
         answer = answer(changeset, card),
         {:ok, done} <- MishkaAutomation.Scope.update(card, :answer, %{answer: answer}, actor) do
      {:ok, struct(RejectForm, %{id: Ash.UUID.generate(), card_id: done.id, run_id: done.run_id})}
    else
      {:error, error} -> {:error, CardForm.refused(error, RejectForm)}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp answer(changeset, card),
    do: %{
      "answer" => "rejected",
      "note" => Ash.Changeset.get_attribute(changeset, :note) || "",
      "reason_kind" => Ash.Changeset.get_attribute(changeset, :reason_kind) || "wrong",
      "lesson" =>
        Card.lesson?(card.decision) and
          Ash.Changeset.get_attribute(changeset, :keep_lesson) != false
    }
end
