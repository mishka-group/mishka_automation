# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.MemoryGiveForm do
  @moduledoc """
  "Keep it to a memory" of a bot (#59): a memory shared with the whole site. With one or more, its searches look in
  those alone.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, KnowledgeMemory}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_memory_give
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

        field :memory_id, :relation do
          required true
          resource KnowledgeMemory
          display_field :name
          search_field :name
          mode :search
          load &Page.memories/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Memory") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the memories of the site") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No other memory shared with the site matches")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only memories shared with the whole site: a bot may answer people who cannot read a project's notes."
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
      accept [:record_id, :memory_id]
      manual {Act, of: Bot, action: :edit, params: &Page.with_memory/2}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    attribute :memory_id, :uuid, allow_nil?: false, public?: true
  end
end
