# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.ItemGiveForm do
  @moduledoc """
  "Give to another bot" (#58): another bot of the item's team, with a few words for it. The page opens it with
  `team_id` and `holder_id`, the bot that has the item now, in its `defaults`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, BotItem}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_give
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

        field :bot_id, :relation do
          required true
          resource Bot
          display_field :name
          search_field :name
          mode :search
          load &Page.others/2

          ui do
            label fn -> dgettext("mishka_gervaz", "To") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the bots of its team") end
            empty_text fn -> dgettext("mishka_gervaz", "No other bot of the team matches") end
          end
        end

        field :words, :textarea do
          max_length 160

          ui do
            rows 2
            label fn -> dgettext("mishka_gervaz", "A note for it") end
            placeholder fn -> dgettext("mishka_gervaz", "This one is about billing.") end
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
      accept [:record_id, :bot_id, :words]
      manual {Act, of: BotItem, action: :give, params: [:bot_id, :words]}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    attribute :bot_id, :uuid, allow_nil?: false, public?: true
    attribute :words, :string, public?: true, constraints: [max_length: 160]
  end
end
