# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.SignalGiveForm do
  @moduledoc """
  "Wake it on a signal" of a bot (#59): the name of a signal, one the site knows
  (`MishkaAutomation.Bots.Signals.known/1`) or one that is still to come.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bot
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_signal_give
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

        field :signals, :combobox do
          required true
          options &Page.signal_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Signal") end
            placeholder fn -> dgettext("mishka_gervaz", "order.paid") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Pick one this site uses, or write a new name: small letters, numbers and dots. What it brings is handed to the bot as data."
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
      accept [:record_id, :signals]
      manual {Act, of: Bot, action: :edit, params: &Page.with_signal/2}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    # Named as the bot's own field, so what the bot refuses is said under it.
    attribute :signals, :string, allow_nil?: false, public?: true
  end
end
