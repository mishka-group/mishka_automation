# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.GiveForm do
  @moduledoc """
  "Give this card to someone else" on the Decisions page (#30): one gervaz form over a resource
  with no table. "To" is a search combobox of the people who may answer the card
  (`MishkaAutomationWeb.Pickers.answerers/2`), read a page at a time, with a note for them.

  The page opens it with `card_id` and `answerer_ids` (`MishkaAutomation.Decisions.People.may_answer/2`)
  in its `defaults`. Saving reads the card again as the person
  (`MishkaAutomation.Decisions.CardForm.card/2`) and gives it through the wait's `:give`, whose
  refusal is drawn under "To"; the saved record carries the card's id.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :card_give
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

        field :to_id, :relation do
          required true
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load_action :read
          load &Pickers.answerers/2

          ui do
            label fn -> dgettext("mishka_gervaz", "To") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end

            empty_text fn ->
              dgettext("mishka_gervaz", "Nobody else who may answer it matches")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only people who may answer this kind of card are listed. They get it in the admin, and in their own chat when they linked it and the site sends cards there."
              )
            end
          end
        end

        field :note, :textarea do
          max_length 500

          ui do
            rows 2
            label fn -> dgettext("mishka_gervaz", "A note for them") end

            placeholder fn ->
              dgettext("mishka_gervaz", "You know this customer better than I do.")
            end
          end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:card_id, :to_id, :note]
      manual MishkaAutomation.Decisions.GiveForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :card_id, :string, public?: true
    attribute :to_id, :uuid, public?: true
    attribute :note, :string, public?: true, constraints: [max_length: 500]
  end
end

defmodule MishkaAutomation.Decisions.GiveForm.Save do
  @moduledoc """
  Gives the card of `MishkaAutomation.Decisions.GiveForm` to the person picked, as the person on
  the page, through the wait's `:give`.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Decisions.{CardForm, GiveForm}

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    card_id = Ash.Changeset.get_attribute(changeset, :card_id)
    to_id = Ash.Changeset.get_attribute(changeset, :to_id)
    note = Ash.Changeset.get_attribute(changeset, :note)

    with {:ok, card} <- CardForm.card(card_id, actor),
         {:ok, _given} <-
           MishkaAutomation.Scope.update(
             card,
             :give,
             %{to_id: to_id, note: note},
             CardForm.answering(actor, card)
           ) do
      {:ok, struct(GiveForm, %{id: Ash.UUID.generate(), card_id: card_id, to_id: to_id})}
    else
      {:error, error} -> {:error, CardForm.refused(error, GiveForm)}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
