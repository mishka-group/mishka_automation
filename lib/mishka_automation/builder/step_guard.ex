# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.StepGuard do
  @moduledoc """
  The Guard of a step (#33): how long one attempt may run and how often it is tried, saved as you
  type (`MishkaAutomation.Builder.Typed`), within `MishkaAutomation.Workflow.Step`'s bounds.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed

  mishka_gervaz do
    form do
      identity do
        name :step_guard
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      groups do
        group :guard do
          fields [:timeout_seconds, :attempts]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :timeout_seconds, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Timeout") end
            description fn -> dgettext("mishka_gervaz", "Seconds one attempt may run.") end
          end
        end

        field :attempts, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Tries") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The first one and its retries, with backoff. Left empty, the workflow's \"When a step fails\" decides."
              )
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
      accept [:timeout_seconds, :attempts]
      manual Typed.Kept

      validate compare(:timeout_seconds,
                 greater_than_or_equal_to: 1,
                 less_than_or_equal_to: 86_400
               ),
               message: dgettext_noop("mishka_gervaz", "From 1 second to one day.")

      validate compare(:attempts, greater_than_or_equal_to: 1, less_than_or_equal_to: 10),
        message: dgettext_noop("mishka_gervaz", "From 1 to 10.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :timeout_seconds, :integer, public?: true
    attribute :attempts, :integer, public?: true
  end
end
