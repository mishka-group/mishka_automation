# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.WrongForm do
  @moduledoc """
  "This example is wrong" (#335): why an example says the wrong thing of good work, in a person's words. Saving
  it writes nothing: the reason goes to the suite's page, which marks the example with it
  (`MishkaAutomation.EvalCase :mark_wrong`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits

  mishka_gervaz do
    form do
      identity do
        name :eval_case_wrong
      end

      source do
        actions do
          create :give
          read :read
        end

        access :update, false
      end

      fields do
        field :reason, :textarea do
          required true
          max_length 300

          ui do
            label fn -> dgettext("mishka_gervaz", "What is wrong with it") end

            placeholder fn ->
              dgettext("mishka_gervaz", "We answer in German now, and it still asks for English.")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Kept with the example, for everyone who reads it. It does not run and does not count until somebody says that it is right."
              )
            end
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

    create :give do
      accept [:reason]
      manual MishkaAutomation.Evals.Page.AnywayForm.Give

      validate string_length(:reason, min: 5, max: 300),
        message: dgettext_noop("mishka_gervaz", "Say why, in 5 to 300 letters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :reason, :string, public?: true, allow_nil?: false
  end
end
