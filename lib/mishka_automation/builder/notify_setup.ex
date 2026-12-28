# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.NotifySetup do
  @moduledoc """
  The Setup of a Notify people step (`MishkaAutomation.StepType.Notify`): "Who is told", a gervaz
  search combobox of people as a card's "Who answers its cards" is
  (`MishkaAutomation.Builder.AskSetup.people/2`), then its title and text as
  `MishkaAutomation.Builder.StepSetup` draws them, saved as you type
  (`MishkaAutomation.Builder.Typed`).

  Each one picked is written as `user:<id>` in the step's `to`; a `role:` or `permission:` the
  draft names (a template's or one written in code) is kept beside them. While the builder looks
  at a snapshot the form shows its values and offers no change.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{AskSetup, Typed}

  mishka_gervaz do
    form do
      identity do
        name :notify_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :to, :relation do
          resource MishkaCmsCore.Accounts.User
          readonly &AskSetup.looking?/1
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search_multi
          load_action :picker_read
          load &AskSetup.people/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Who is told") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end
            empty_text fn -> dgettext("mishka_gervaz", "Nobody of this site matches") end

            description fn ->
              dgettext("mishka_gervaz", "Each of them finds the notification in their bell.")
            end
          end
        end

        field :settings, :key_map do
          live_errors true
          readonly &AskSetup.looking?/1
          options fn state -> Typed.people_keys(state.defaults, :to) end

          ui do
            label fn -> dgettext("mishka_gervaz", "What it says") end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:to, :settings]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :to, {:array, :string}, public?: true
    attribute :settings, :map, public?: true
  end
end
