# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Reader do
  @moduledoc """
  The reader of words from outside (#391, ADR 0100): a step that asks a model with no tool, and takes only the answers it
  said beforehand. Classify and Extract (`ai.classify`, `ai.extract`) are readers by themselves as soon as what they read is
  marked (`MishkaAutomation.Guard.Words`); an admin picks nothing and learns nothing new.

    * **What it reads** is clean first (`MishkaAutomation.Guard.Clean`), as for every step that asks a model.
    * **What it answers** is checked against its shape with guarded_struct. A label of a list, a yes or no, a number and a
      date leave it without the mark (`c:MishkaAutomation.StepType.typed/1`, `MishkaAutomation.Guard.Typed`); a text is held
      to its length and keeps it.
    * **An answer that does not fit** is asked for once more and never again, and a refusal not at all: the step ends on
      `unsure`, `invalid` or `refused`, not as a failure a retry would read the same words for. With no pipe for that
      outcome a person looks at it (`unsure?/2`, `MishkaAutomation.Engine.Walk`).

  A step type of an extension is a reader when it asks a model (`kind: :ai`) and names its `typed/1`.

  ## Another reader

  A plugin of `"automation:guard:reader"` (`MishkaAutomation.Events.guard_reader/0`) answers in the model's place, such as a
  small model of your own. What it answers is checked as the model's is.

      def call(%{answer: nil, schema: _schema, messages: [%{content: text}]} = data),
        do: {:reply, %{data | answer: %{"label" => MyReader.sort(text), "why" => "", "confidence" => 90}}}
  """

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Events
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType

  @doc """
  What a plugin answers in the model's place, or nil when none does and the model is asked. `asked` is the call:
  its `:schema`, `:system`, `:messages`, `:site_id`, `:run_id` and `:step_id`. A plugin that fails answers nothing.
  """
  @spec answered(map()) :: map() | nil
  def answered(asked) do
    asked = asked |> Map.take([:schema, :system, :messages, :site_id, :run_id, :step_id])

    case Hooks.call(Events.guard_reader(), Map.put(asked, :answer, nil), asked[:site_id]) do
      %{answer: %{} = answer} when not is_struct(answer) -> answer
      _nobody -> nil
    end
  end

  @doc "Whether `step` is a reader that ended on an `outcome` which says that it could not tell."
  @spec unsure?(map(), String.t()) :: boolean()
  def unsure?(%{"type" => type}, outcome) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        info = Plugins.values(module)

        info.kind == :ai and function_exported?(module, :typed, 1) and
          (outcome == "unsure" or outcome in StepType.failures(info))

      :error ->
        false
    end
  end
end
