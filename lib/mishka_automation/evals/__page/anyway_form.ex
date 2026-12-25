# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.AnywayForm do
  @moduledoc """
  "Publish anyway" (#332): why a draft its examples stop goes live, in a person's words. Saving it
  writes nothing: the reason goes to the window that asked, and with the publish to the version and to
  the workflow's activity.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    fragments: [MishkaAutomation.Evals.Page.Reason],
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits

  mishka_gervaz do
    form do
      identity do
        name :eval_publish_anyway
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
            label fn -> dgettext("mishka_gervaz", "The reason it goes live anyway") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The example is out of date: the rule is 80 letters now.")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Kept with the version and your name, for everyone who reads it."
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
end
