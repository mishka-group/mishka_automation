# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AddPipe do
  @moduledoc """
  "Add a condition and a pipe" and "Add a loop" (#33), one form: a blue condition pipe from one group to
  another, taken when a value an earlier step handed on fits; or, opened with `loop: true` in its
  defaults, an amber pipe back to an earlier group (or the same one) with a cap of 2 to 5 runs (the first counted),
  after which the run takes the group's next pipe, or its path ends there when there is none.

  "When this value" offers only what a rule may read where the pipe leaves (`values/1`), and
  "Path in it" reads a key inside that value (`result.level` of a step's output). It must be
  chosen unless the loop goes round while an expression is true; when the From group has nothing
  to read yet, the line under it says to add a step before the pipe first (`value_words/1`).

  A loop goes round again when a value compares (`while` `"value"`, a `loop` pipe) or while an
  expression is true (`while` `"lua"`, a `script_loop` pipe with that `script`, which asks for no
  value). The expression choice is offered only to a person with the script permission
  (`script_writer?` in `defaults`, `offers_lua?/1`); the editor's session refuses code from anyone
  else in any case. Its language (`language`) is a choice only when more than one is offered
  (`languages` in `defaults`, `MishkaAutomation.Builder.Typed.languages?/1`); else it is Lua.
  """
  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    fragments: [MishkaAutomation.Builder.Edits.Fragment]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{AddPipe, Edits, Typed}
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
          fields [:from, :to, :while, :value, :path, :is, :compared_with]

          ui do
            columns 2
          end
        end

        # A code editor takes the whole width, with the language it is written in.
        group :expression do
          fields [:language, :script]
        end

        group :about do
          fields [:name, :rounds]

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

        field :while, :select do
          virtual true

          options fn ->
            [
              {dgettext("mishka_gervaz", "A value compares"), "value"},
              {dgettext("mishka_gervaz", "An expression is true"), "lua"}
            ]
          end

          visible &AddPipe.offers_lua?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Go round again when") end
          end
        end

        field :value, :select do
          virtual true
          options &AddPipe.values/1
          visible fn state -> not AddPipe.lua?(state) end

          ui do
            label fn -> dgettext("mishka_gervaz", "When this value") end

            description &AddPipe.value_words/1
          end
        end

        field :path, :text do
          virtual true
          visible fn state -> not AddPipe.lua?(state) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Path in it") end
            placeholder fn -> "result.level" end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Optional: a key inside the value, dots between the keys. Empty: the whole value."
              )
            end
          end
        end

        field :is, :select do
          virtual true
          options fn -> Condition.operators() end
          visible fn state -> not AddPipe.lua?(state) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Is") end
          end
        end

        field :compared_with, :text do
          virtual true

          visible fn state ->
            not AddPipe.lua?(state) and Condition.valued?(FormState.value(state, :is, "eq"))
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Compared with") end
            placeholder fn -> dgettext("mishka_gervaz", "approved") end
          end
        end

        field :language, :select do
          virtual true
          options &Typed.languages/1
          visible fn state -> AddPipe.lua?(state) and Typed.languages?(state) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Written in") end
          end
        end

        field :script, :textarea do
          virtual true
          visible &AddPipe.lua?/1

          ui do
            label fn ->
              dgettext("mishka_gervaz", "Go round again while this expression is true")
            end

            rows 3
            extra &Typed.code_box(&1, :loop)

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It reads round (the rounds already gone, 0 the first time) and the run's input, steps, trigger and run.number, and calls nothing. For example: round < 3 and steps.check.output.score < 8."
              )
            end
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
            label fn -> dgettext("mishka_gervaz", "At most this many runs") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The runs of the group, the first one counted: 4 means 4 runs. Every loop needs a cap. After it, the run takes the group's next pipe, or its path ends there when there is none."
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
      argument :path, :string
      argument :is, :string, default: "eq"
      argument :compared_with, :string
      argument :rounds, :integer
      argument :while, :string, default: "value"
      argument :script, :string
      argument :language, :string
      manual {Make, form: :add_pipe}

      validate match(:path, ~r/^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$/),
        where: [present(:path)],
        message:
          dgettext_noop(
            "mishka_gervaz",
            "Write keys of letters, digits and _, with dots between them, like result.level."
          )

      validate string_length(:name, max: 28),
        message: dgettext_noop("mishka_gervaz", "At most 28 characters.")

      validate argument_does_not_equal(:to, arg(:from)),
        where: [absent(:rounds)],
        message:
          dgettext_noop(
            "mishka_gervaz",
            "A pipe goes to another group. For the same group, add a loop."
          )

      validate compare(:rounds, greater_than_or_equal_to: 2, less_than_or_equal_to: 5),
        where: [present(:rounds)],
        message: dgettext_noop("mishka_gervaz", "At least 2, at most 5.")

      validate one_of(:while, ["value", "lua"]),
        message: dgettext_noop("mishka_gervaz", "Choose a value or an expression.")

      validate present(:script),
        where: [argument_equals(:while, "lua")],
        message: dgettext_noop("mishka_gervaz", "Write the expression the loop goes round while.")

      validate present(:value),
        where: [argument_does_not_equal(:while, "lua")],
        message: dgettext_noop("mishka_gervaz", "Choose the value the rule reads.")

      validate Compared, where: [argument_does_not_equal(:while, "lua")]
    end
  end

  @doc """
  Whether the form offers a loop that goes round while an expression is true: only "Add a
  loop" (`loop: true`), and only to a person who may write Lua (`Typed.lua_read_only?/1`).
  """
  @spec offers_lua?(map()) :: boolean()
  def offers_lua?(%{defaults: %{loop: true}} = state), do: not Typed.lua_read_only?(state)
  def offers_lua?(_state), do: false

  @doc """
  The values "When this value" offers: those a rule may read where the pipe leaves, the group
  chosen as From (`readable` in the form's `defaults`, by group,
  `MishkaAutomationWeb.Builder.FormWindow.defaults/3`).
  """
  @spec values(map()) :: [{String.t(), String.t()}]
  def values(%{defaults: %{readable: readable} = defaults} = state) when is_map(readable) do
    from = FormState.value(state, :from, defaults[:from])
    Map.get(readable, from, [])
  end

  def values(_state), do: []

  @doc """
  The words under "When this value": what it offers, or, when the From group has nothing to read
  yet (`no_values?/1`), to add a step before the pipe first.
  """
  @spec value_words(map()) :: String.t()
  def value_words(state) do
    case no_values?(state) do
      true ->
        dgettext(
          "mishka_gervaz",
          "Add a step before this pipe first; a rule can read only what an earlier step hands on."
        )

      false ->
        dgettext(
          "mishka_gervaz",
          "A value that a step before this pipe handed on: one in the From group or in a group that runs before it."
        )
    end
  end

  @doc """
  Whether "When this value" has nothing to offer (`values/1` is empty, as from a group with no
  step yet) where it is asked, so the form says to add a step first.
  """
  @spec no_values?(map()) :: boolean()
  def no_values?(state), do: not lua?(state) and values(state) == []

  @doc "Whether the loop being added goes round while an expression is true."
  @spec lua?(map()) :: boolean()
  def lua?(state), do: offers_lua?(state) and FormState.value(state, :while, "value") == "lua"
end
