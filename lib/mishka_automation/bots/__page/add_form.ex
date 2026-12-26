# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.AddForm do
  @moduledoc """
  "Add a bot" of a team (#58): a bot of the site that is in no team joins it, with what waits for it.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bot
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_add
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :team_id, :hidden

        field :record_id, :relation do
          required true
          resource Bot
          display_field :name
          search_field :name
          mode :search
          load &Page.free_bots/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Bot") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the bots that are in no team") end
            empty_text fn -> dgettext("mishka_gervaz", "No bot without a team matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It works at the team's level at most, and its spend counts in the team's budget."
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
      accept [:record_id, :team_id]
      manual {Act, of: Bot, action: :move, params: [:team_id]}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    attribute :team_id, :uuid, allow_nil?: false, public?: true
  end
end
