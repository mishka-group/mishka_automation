# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.MoveStep do
  @moduledoc "\"Move a step to another group\" (#33): the group it goes to the end of."
  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    fragments: [MishkaAutomation.Builder.Edits.Fragment]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomation.Builder.Edits.Make

  mishka_gervaz do
    form do
      identity do
        name :move_step
      end

      source do
        actions do
          create :move
          read :read
        end

        access :update, false
      end

      fields do
        field :subject, :hidden
        field :name, :hidden

        field :from, :hidden do
          virtual true
        end

        field :to, :select do
          virtual true
          options &Edits.choices(&1, :groups)

          ui do
            label fn -> dgettext("mishka_gervaz", "Group") end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :move do
      accept [:subject, :name]
      argument :from, :string
      argument :to, :string, allow_nil?: false
      manual {Make, form: :move_step}

      validate argument_does_not_equal(:to, arg(:from)),
        message: dgettext_noop("mishka_gervaz", "It is already in this group.")
    end
  end
end
