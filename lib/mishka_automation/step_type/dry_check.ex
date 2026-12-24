# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.DryCheck do
  @moduledoc """
  What a step that changes something would meet, asked in a trial of an eval suite in place of doing
  it (#330, `MishkaAutomation.Engine.Sandbox`): the answer of its type's
  `c:MishkaAutomation.StepType.dry_check/2`, kept beside what the step would have sent as
  `%{"answer" => "accepts" | "refuses" | "unknown", "said" => sentence}`. The check "The action would
  accept it" (`MishkaAutomation.Evals.Check.Accepts`) reads it.

  A type without the callback says that it was only written down.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @typedoc "Whether the action would take what the step hands it, and why, in one or two sentences."
  @type answer :: {:accepts | :refuses | :unknown, String.t()}

  @doc "What `module` answers for its built `settings` in `context`, as it is kept."
  @spec of(module(), struct() | nil, map()) :: map()
  def of(module, settings, context) do
    {answer, said} =
      case function_exported?(module, :dry_check, 2) do
        true -> module.dry_check(settings, context)
        false -> {:unknown, untried()}
      end

    %{"answer" => to_string(answer), "said" => said}
  end

  @doc "What is said of a step nothing can try."
  @spec untried() :: String.t()
  def untried,
    do: gettext("Written down, not checked: this action cannot be tried without doing it.")
end
