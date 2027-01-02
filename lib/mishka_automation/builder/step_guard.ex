# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.StepGuard do
  @moduledoc """
  The Guard of a step (#33): when a person looks at it (`review`, #155: by the level, before it
  runs, after it runs, or only if it fails, `reviews/0`; not offered on a step that asks a person
  itself, `asks_itself?` in the form's `defaults`), how long one attempt may run, how often it is tried, and what happens
  if it still fails after its tries (`fallback`, one of the installed fallbacks,
  `MishkaAutomation.Fallback`, or its group's rules), saved as you type
  (`MishkaAutomation.Builder.Typed`), within `MishkaAutomation.Workflow.Step`'s bounds. "If it
  still fails" is offered in a group that runs in order (`in_order?` in the form's `defaults`),
  where the engine reads it (`MishkaAutomation.Workflow.Draft`). A step with outcomes of its own, such as
  a Classify's labels, also says on which of them a run may end (`ends_on`, its choices `own_ends` in the
  form's `defaults`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{GroupSetup, StepGuard, Typed}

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
          fields [:review, :timeout_seconds, :attempts, :fallback, :ends_on]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :review, :select do
          options &StepGuard.reviews/0
          visible fn state -> state.defaults[:asks_itself?] != true end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "When a person looks at this step") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A step can be stricter than the level, never looser."
              )
            end
          end
        end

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

        field :fallback, :select do
          options fn -> GroupSetup.choices(:fallbacks) end
          visible fn state -> state.defaults[:in_order?] == true end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "If it still fails") end
            placeholder fn -> dgettext("mishka_gervaz", "Its group decides") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "After its tries. Its group's rules decide unless you choose. On the last step, the group's \"If it fails\" pipe leads first."
              )
            end
          end
        end

        field :ends_on, :multi_select do
          options fn state -> state.defaults[:own_ends] || [] end
          visible fn state -> state.defaults[:own_ends] not in [nil, []] end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "A run may end here when") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Pick the answers after which nothing more has to happen. The run then ends well, with no warning. A pipe for an answer leads on all the same."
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
      accept [:review, :timeout_seconds, :attempts, :fallback, :ends_on]
      manual Typed.Kept

      validate one_of(:review, ["level", "before", "result", "error"])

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
    attribute :fallback, :string, public?: true

    attribute :review, :string, public?: true
    attribute :ends_on, {:array, :string}, public?: true
  end

  @doc """
  The choices of "When a person looks at this step", each with what it does: by the level of the
  workflow (the default), before the step runs, after it runs, or only if it fails.
  """
  @spec reviews() :: [{String.t(), String.t()}]
  def reviews do
    [
      {dgettext("mishka_gervaz", "By the level: it follows the workflow's level, nothing extra"),
       "level"},
      {dgettext("mishka_gervaz", "Before: a person approves before it runs, at every level"),
       "before"},
      {dgettext(
         "mishka_gervaz",
         "After: it runs, then a person looks at the result before the run goes on"
       ), "result"},
      {dgettext(
         "mishka_gervaz",
         "If it fails: a person is asked only when it fails after its tries"
       ), "error"}
    ]
  end
end
