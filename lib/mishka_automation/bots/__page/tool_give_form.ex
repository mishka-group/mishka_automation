# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.ToolGiveForm do
  @moduledoc """
  "Give it a tool" of a bot (#59): one tool or more of the library that it lacks and the person may use, with one policy
  and why it needs them. All are given, or none (`MishkaAutomation.BotTool`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Resources.Actions.GiveBotTools
  alias MishkaAutomationWeb.Templates.ToolsPick

  mishka_gervaz do
    form do
      identity do
        name :bot_tool_give
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :bot_id, :hidden

        field :tools, ToolsPick do
          default []

          ui do
            label fn -> dgettext("mishka_gervaz", "Tool") end
          end
        end

        field :policy, :select do
          default "ask"
          options &Page.policy_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Policy") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A tool that changes something should start as \"Asks first\"."
              )
            end
          end
        end

        field :why, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Why it needs it") end
            placeholder fn -> dgettext("mishka_gervaz", "It answers where an order is") end
          end
        end
      end

      events ToolsPick

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:bot_id, :tools, :policy, :why]
      manual GiveBotTools
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :bot_id, :uuid, allow_nil?: false, public?: true

    attribute :tools, {:array, :string},
      allow_nil?: false,
      public?: true,
      default: [],
      constraints: [max_length: 40, items: [max_length: 200]]

    attribute :policy, :atom,
      allow_nil?: false,
      public?: true,
      default: :ask,
      constraints: [one_of: [:alone, :ask, :never]]

    attribute :why, :string, public?: true, constraints: [max_length: 120]
  end
end
