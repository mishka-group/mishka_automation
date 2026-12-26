# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.ItemRewordForm do
  @moduledoc """
  "Change it" of a reply a bot has ready (#58): the words that go out once a person sends them. Saving runs the item's
  `:reword`; it still waits for "Send the reply".
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_reword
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
            label fn -> dgettext("mishka_gervaz", "The reply") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It still waits for \"Send the reply\", and the trail says that you changed it."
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
      accept [:record_id, :answer]
      manual {Act, of: BotItem, action: :reword, params: [:answer]}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true

    attribute :answer, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 20_000]
  end
end
