# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.BotMoveForm do
  @moduledoc """
  "Move to another team" of a bot (#59), and "Add a bot" of a team (#58): the bot goes with what waits for it, and works
  at the team's level at most. An empty team leaves the bot on its own.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, BotTeam}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_move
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

        field :team_id, :relation do
          resource BotTeam
          display_field :name
          search_field :name
          mode :search
          load &Page.teams/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Team") end
            placeholder fn -> dgettext("mishka_gervaz", "On its own") end
            empty_text fn -> dgettext("mishka_gervaz", "No team of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "What waits for it goes along. It works at the team's level at most, and its spend counts in the team's budget."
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
    attribute :team_id, :uuid, public?: true
  end
end
