# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.ConditionSetup do
  @moduledoc """
  The Setup of a Choose a path step (`MishkaAutomation.StepType.Condition`): whether all its
  rules must hold or any one, and its rules, one row each (a value of the run, how it is compared,
  and what with), added and removed row by row and saved as you type
  (`MishkaAutomation.Builder.Typed`). A row whose operator takes no value, "is empty" or "is not
  empty", draws no Compared with.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed

  mishka_gervaz do
    form do
      identity do
        name :condition_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :match, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Every rule holds"), "all"},
              {dgettext("mishka_gervaz", "Any one rule holds"), "any"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Goes the true way when") end
          end
        end

        field :rules, :nested do
          row_label fn _rule, index ->
            dgettext("mishka_gervaz", "Rule %{n}", n: index + 1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Rules") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a rule") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end
          end

          nested_field :path, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "When this value") end
              placeholder "steps.fetch.output.status"
            end
          end

          nested_field :op, :select do
            options MishkaAutomation.StepType.Condition.operators()

            ui do
              label fn -> dgettext("mishka_gervaz", "Is") end
            end
          end

          nested_field :value, :text do
            visible fn row -> MishkaAutomation.StepType.Condition.valued?(row["op"]) end

            ui do
              label fn -> dgettext("mishka_gervaz", "Compared with") end
            end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:match, :rules]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :match, :string, public?: true
    attribute :rules, {:array, :map}, public?: true, default: []
  end
end
