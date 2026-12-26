# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.LevelLowerForm do
  @moduledoc """
  "Lower it" of a team (#58): its new level, one of those below, and why. It takes effect at once, for each of its bots.

  The page opens it with `defaults`: `record_id`, `level` (one below) and `levels`, the choices.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Page.Act
  alias MishkaAutomation.BotTeam

  mishka_gervaz do
    form do
      identity do
        name :bot_team_lower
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

        field :level, :segmented do
          required true
          options fn state -> state.defaults[:levels] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "New level") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only a lower level can be chosen here. Going up is asked for with \"Ask to go up\"."
              )
            end
          end
        end

        field :why, :text do
          required true
          max_length 200

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end
            placeholder fn -> dgettext("mishka_gervaz", "Two answers this week were wrong") end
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
      accept [:record_id, :level, :why]
      manual {Act, of: BotTeam, action: :lower, params: [:level, :why]}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    attribute :level, :integer, allow_nil?: false, public?: true, constraints: [min: 1, max: 3]
    attribute :why, :string, allow_nil?: false, public?: true, constraints: [max_length: 200]
  end
end
