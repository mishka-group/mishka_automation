# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Rename do
  @moduledoc """
  "Rename the step" and "Rename the group" (#33), one form: opened with `of: "step"` a name of at
  most 40 characters, with `of: "group"` one of at most 24.
  """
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
        name :rename
      end

      source do
        actions do
          create :rename
          read :read
        end

        access :update, false
      end

      fields do
        field :subject, :hidden

        field :of, :hidden do
          virtual true
        end

        field :name, :text do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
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

    create :rename do
      accept [:subject, :name]
      argument :of, :string, default: "step", constraints: [match: ~r/^(step|group)$/]
      manual {Make, form: :rename}

      validate present([:subject, :name]),
        message: dgettext_noop("mishka_gervaz", "Write a name.")

      validate string_length(:name, max: 40),
        where: [argument_equals(:of, "step")],
        message: dgettext_noop("mishka_gervaz", "At most 40 characters.")

      validate string_length(:name, max: 24),
        where: [argument_equals(:of, "group")],
        message: dgettext_noop("mishka_gervaz", "At most 24 characters.")
    end
  end
end
