# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.StepSandbox do
  @moduledoc """
  The Sandbox of a step in the Builder: what a sandbox run does with it
  (`MishkaAutomation.Workflow.Step.Sandbox`), saved as you type (`MishkaAutomation.Builder.Typed`).

    * The default, named for what the sandbox does with a step of its type
      (`MishkaAutomation.Engine.Sandbox`): write it down (an AI step calls no model), answer a person's step at once, wait
      for real, or run a read as usual. It leaves no `sandbox` on the step.
    * "Answer with": the outcome (one of its type's, or `error` for its failure path) and the
      output it hands on, so the steps after it see what a real answer would give.
    * "Run it for real", offered only for a type with `sandbox_runs`
      (`MishkaAutomation.Engine.Sandbox.runs_for_real?/1`). An AI step's says it costs money: its
      call goes through the site's budgets like any other.

  The form's `defaults` name the choices: `modes` and `outcomes`, as `{label, value}`.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :step_sandbox
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :mode, :select do
          options &Edits.choices(&1, :modes)

          ui do
            label fn -> dgettext("mishka_gervaz", "In a sandbox run") end
          end
        end

        field :outcome, :select do
          options &Edits.choices(&1, :outcomes)
          visible fn state -> FormState.value(state, :mode, "record") == "answer" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Outcome") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The path it takes. \"error\" tries its failure path, with no retry."
              )
            end
          end
        end

        field :output, :json do
          visible fn state -> FormState.value(state, :mode, "record") == "answer" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Output") end
            rows 5
            placeholder ~S(\{"status": 200, "message": "..."\})

            description fn ->
              dgettext(
                "mishka_gervaz",
                "What it hands on, as a real run would. Later steps read it as steps.<id>.output. For error, \"message\" is the failure's sentence."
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
      accept [:mode, :outcome, :output]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :mode, :string, public?: true
    attribute :outcome, :string, public?: true
    attribute :output, :map, public?: true
  end
end
