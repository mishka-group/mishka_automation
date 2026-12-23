# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunAdmin do
  @moduledoc """
  The "Run now" form of the Workflows page (#28) for `MishkaAutomation.Run`, as mishka_gervaz
  declares it: it starts a run through `:start` with its input, in the sandbox or not, and why.

  A master on All sites starts it through `:master_start` on the workflow's site, which the form's
  Site field shows and does not let them change; anyone else through `:start` on their own site.

  The page opens it with `defaults`: `workflow_id`, `site_id` (the workflow's), `sandbox` (on for
  a draft) and `input_rows`,
  the names of the workflow's input with each box's placeholder (`MishkaAutomation.Schema.input_rows/1`:
  its input shape's fields, a list or a group typed as JSON, or `input` when it has none), which
  become the rows of the Input field (`MishkaAutomationWeb.FieldTypes.RunInput`); a name that takes a
  file of the media library is picked in "Or a file" (`file_id`) instead. The page draws
  its buttons in the window's footer bar (`submit={:external}`).

  "Stand-in outputs" (`stand_ins`) shows only while the sandbox is on; a run page fills it from its
  run's answers (`stand_ins` in `defaults`). A run sent with the sandbox off starts without them,
  whatever the field held before it was hidden. "Run again" opens it with an earlier run's input
  (`input_given` in `defaults`): a box nobody changed sends the value that run had, a number or a
  list among them, not the text the box shows (`MishkaAutomation.Helpers.RunStart`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.{RunStart, SiteField}
  alias MishkaAutomationWeb.FieldTypes.RunInput

  mishka_gervaz do
    form do
      identity do
        name :run_now
      end

      source do
        actions do
          create {:master_start, :start}
          update {:master_cancel, :cancel}
          read :read
        end
      end

      fields do
        field :site_id, :relation do
          restricted true
          show_on :create
          readonly &SiteField.handed?/1
          display_field :name
          search_field :name
          mode :search

          ui do
            label &SiteField.label/0
          end
        end

        field :workflow_id, :hidden

        field :input, RunInput do
          options &RunInput.rows/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Input") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The names come from the trigger of the workflow. A missing value stops the run at its first step."
              )
            end
          end
        end

        field :file_id, :relation do
          virtual true
          resource MishkaCmsCore.Runtime.Media
          display_field :name
          search_field :name
          mode :search
          load &RunInput.files/2
          visible &RunInput.file?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Or a file") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "Choose a file from the media library (PDF, text, Markdown, CSV, a recording)"
              )
            end
          end
        end

        field :sandbox, :toggle do
          ui do
            label fn -> dgettext("mishka_gervaz", "Run it in the sandbox") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Real input, but every outside action is only written down unless a step is set to run for real: that one calls its model, or acts, and may cost money."
              )
            end
          end
        end

        field :stand_ins, :json do
          visible fn state ->
            MishkaAutomationWeb.FormState.value(state, :sandbox, "false") == "true"
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Stand-in outputs") end
            rows 6
            placeholder ~S(\{"check": \{"outcome": "unhealthy", "output": \{"status": 503\}\}\})

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A step named here answers this outcome and output instead of running, so the sandbox can try the path a real answer would take."
              )
            end
          end
        end

        field :reason, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Why (shown on the run)") end
            placeholder fn -> dgettext("mishka_gervaz", "Checking the fix of this morning") end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Start the run") end
          loading_label fn -> dgettext("mishka_gervaz", "Starting…") end
        end
      end

      hooks do
        before_save fn %{"form" => values} = params, state ->
          Map.put(
            params,
            "form",
            values |> RunStart.unchanged(state.defaults) |> RunStart.stand_ins()
          )
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
