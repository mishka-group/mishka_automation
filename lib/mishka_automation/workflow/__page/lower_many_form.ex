# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.LowerManyForm do
  @moduledoc """
  "Lower the level of <n> workflows", a bulk action of the Workflows page (#28), as mishka_gervaz
  declares it: the new level and why. It holds and lowers nothing itself: `:choose` checks the
  answer, and the page lowers each picked workflow that is above that level through its
  `:lower_level`, as the person, and says how many.

  The page opens it with `defaults`: `levels` (the choices, `{label, level}`) and `level`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :lower_many
      end

      source do
        actions do
          create :choose
          read :read
        end

        access :update, false
      end

      fields do
        field :level, :select do
          required true
          options fn state -> state.defaults[:levels] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "New level") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A workflow that is already at or under this level stays as it is."
              )
            end
          end
        end

        field :reason, :text do
          required true
          max_length 500

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end
            placeholder fn -> dgettext("mishka_gervaz", "A check started to fail") end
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

    create :choose do
      description "Checks the new level and why; nothing is saved."
      accept [:level, :reason]

      validate present(:level), message: dgettext_noop("mishka_gervaz", "Choose the new level.")

      validate present(:reason),
        message: dgettext_noop("mishka_gervaz", "Please say why, in a few words.")

      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :level, :integer, public?: true, constraints: [min: 1, max: 4]
    attribute :reason, :string, public?: true, constraints: [max_length: 500, trim?: true]
  end
end
