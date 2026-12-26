# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.SkillGiveForm do
  @moduledoc """
  "Add a skill" of a bot (#59): a live skill of the library, the site's own or one every site has, that every
  workflow of the site may use. The bot loads it when its work calls for it.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, Skill}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_skill_give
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

        field :skill_id, :relation do
          required true
          resource Skill
          display_field :title
          search_field :title
          mode :search
          load_action :for_site
          load &Page.skills/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Skill") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the live skills") end
            empty_text fn -> dgettext("mishka_gervaz", "No live skill that it lacks matches") end

            description fn ->
              dgettext("mishka_gervaz", "It costs nothing until it is loaded.")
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
      accept [:record_id, :skill_id]
      manual {Act, of: Bot, action: :edit, params: &Page.with_skill/2}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    attribute :skill_id, :uuid, allow_nil?: false, public?: true
  end
end
