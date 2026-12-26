# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.LeadForm do
  @moduledoc """
  "Who leads" of a team (#58): another of its bots gets what is written to the team. What waits for the
  one that led stays with it.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, BotTeam}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_lead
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

        field :lead_id, :relation do
          required true
          resource Bot
          display_field :name
          search_field :name
          mode :search
          load &Page.others/2

          ui do
            label fn -> dgettext("mishka_gervaz", "The lead") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a bot of this team") end
            empty_text fn -> dgettext("mishka_gervaz", "No other bot of this team matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It gets what is written to the team. What waits for the lead of today stays with it."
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
      accept [:record_id, :lead_id]
      manual {Act, of: BotTeam, action: :edit, params: [:lead_id]}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    attribute :lead_id, :uuid, allow_nil?: false, public?: true
  end
end
