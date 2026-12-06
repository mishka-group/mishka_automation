# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AddPipe do
  @moduledoc """
  "Add a condition and a pipe" and "Add a loop" (#33), one form: a green pipe from one group to
  another, taken when a value an earlier step handed on fits; or, opened with `loop: true` in its
  defaults, an amber pipe back to an earlier group (or the same one) with a cap of 1 to 5 rounds,
  after which the run takes the group's other pipe.
  """
  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    fragments: [MishkaAutomation.Builder.Edits.Fragment]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomation.Builder.Edits.{Compared, Make}
  alias MishkaAutomation.StepType.Condition
  alias Phoenix.LiveView.JS

  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :add_pipe
      end

      source do
        actions do
          create :add
          read :read
        end

        access :update, false
      end

      groups do
        group :pipe do
          fields [:from, :to, :value, :is, :compared_with, :name, :rounds]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :from, :select do
          virtual true
          options &Edits.choices(&1, :groups)

          ui do
            label fn -> dgettext("mishka_gervaz", "From group") end
          end
        end

        field :to, :select do
          virtual true
          options &Edits.choices(&1, :groups)

          ui do
            label fn -> dgettext("mishka_gervaz", "To group") end
          end
        end

        field :value, :select do
          virtual true
          options &Edits.choices(&1, :steps)

          ui do
            label fn -> dgettext("mishka_gervaz", "When this value") end

            description fn ->
              dgettext("mishka_gervaz", "A value that an earlier step handed on.")
            end
          end
        end

        field :is, :select do
          virtual true
          options fn -> Condition.operators() end

          ui do
            label fn -> dgettext("mishka_gervaz", "Is") end
          end
        end

        field :compared_with, :text do
          virtual true
          visible fn state -> Condition.valued?(FormState.value(state, :is, "eq")) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Compared with") end
            placeholder fn -> dgettext("mishka_gervaz", "approved") end
          end
        end

        field :name, :text do
          ui do
            label fn -> dgettext("mishka_gervaz", "Name on the pipe") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Optional, at most 28 characters. Empty: the pipe shows its condition, or a loop its rounds."
              )
            end
          end
        end

        field :rounds, :number do
          virtual true
          visible fn state -> state.defaults[:loop] == true end

          ui do
            label fn -> dgettext("mishka_gervaz", "At most this many rounds") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every loop needs a cap. After it, the run takes the other pipe or asks a person."
              )
            end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2

        js do
          after_save fn _id -> JS.push("close_window", target: "#pb-root") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :add do
      accept [:name]
      argument :from, :string, allow_nil?: false
      argument :to, :string, allow_nil?: false
      argument :value, :string
      argument :is, :string, default: "eq"
      argument :compared_with, :string
      argument :rounds, :integer
      manual {Make, form: :add_pipe}

      validate string_length(:name, max: 28),
        message: dgettext_noop("mishka_gervaz", "At most 28 characters.")

      validate argument_does_not_equal(:to, arg(:from)),
        where: [absent(:rounds)],
        message:
          dgettext_noop(
            "mishka_gervaz",
            "A pipe goes to another group. For the same group, add a loop."
          )

      validate compare(:rounds, greater_than_or_equal_to: 1, less_than_or_equal_to: 5),
        where: [present(:rounds)],
        message: dgettext_noop("mishka_gervaz", "At least 1, at most 5.")

      validate Compared
    end
  end
end
