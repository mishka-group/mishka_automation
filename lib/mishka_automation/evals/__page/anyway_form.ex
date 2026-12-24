# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.AnywayForm do
  @moduledoc """
  "Publish anyway" (#332): why a draft its examples stop goes live, in a person's words. Saving it
  writes nothing: the reason goes to the window that asked, and with the publish to the version and to
  the workflow's activity.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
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
                "Kept on the version and in the site's activity log, with the examples that got worse."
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

defmodule MishkaAutomation.Evals.Page.AnywayForm.Give do
  @moduledoc "The manual create of `MishkaAutomation.Evals.Page.AnywayForm`: the reason back, nothing written."
  use Ash.Resource.ManualCreate

  @impl true
  def create(changeset, _opts, _context) do
    reason = changeset |> Ash.Changeset.get_attribute(:reason) |> String.trim()
    {:ok, struct(changeset.resource, id: Ash.UUID.generate(), reason: reason)}
  end
end
