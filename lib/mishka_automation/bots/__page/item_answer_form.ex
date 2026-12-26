# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.ItemAnswerForm do
  @moduledoc """
  "Answer in its place" (#58): what a person tells whoever wrote to a bot. Saving runs the item's `:answer`,
  which also takes the talk over, so the bot is silent in it until it is given back.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_answer
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :record_id, :hidden

        field :answer, :textarea do
          required true
          max_length 800

          ui do
            rows 6
            label fn -> dgettext("mishka_gervaz", "Your answer") end
            placeholder fn -> dgettext("mishka_gervaz", "Refunds take five working days.") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It goes out as the answer of the bot, and the trail says that you wrote it."
              )
            end
          end
        end

        field :rule, :textarea do
          max_length 600

          ui do
            rows 2
            label fn -> dgettext("mishka_gervaz", "Keep this as a rule") end

            placeholder fn ->
              dgettext("mishka_gervaz", "A refund takes five working days, also in summer.")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Leave it empty for none. With one, the next item like this needs no person."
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
      accept [:record_id, :answer, :rule]
      manual {Act, of: BotItem, action: :answer, params: [:answer, :rule]}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    attribute :answer, :string, allow_nil?: false, public?: true, constraints: [max_length: 800]
    attribute :rule, :string, public?: true, constraints: [max_length: 600]
  end
end
