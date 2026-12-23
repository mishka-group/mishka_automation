# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Called do
  @moduledoc """
  The rule "It would act" (`rule.called`): the step `step`, one that changes something, would have run
  with what the trial came to, or, with `called` off, would not have. An example whose right answer
  is to do nothing says so with this rule.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.called",
    label: "It would act",
    summary: "A step that changes something would run, or would not.",
    settings: MishkaAutomation.Evals.Check.Called.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: %{"failed" => failed}}, _options, _context),
    do: failed |> Read.stopped() |> Verdict.fail()

  def grade(%{data: data}, %{step: id, called: called}, _context) do
    step = get_in(data, ["steps", id])
    name = step["name"] || id
    opts = [evidence: %{step: id, called: step != nil}]

    case {step != nil, called} do
      {true, true} -> Verdict.pass(gettext("{$step} would have run.", step: name), opts)
      {false, false} -> Verdict.pass(gettext("{$step} would not have run.", step: name), opts)
      {true, false} -> Verdict.fail(gettext("{$step} would have run.", step: name), opts)
      {false, true} -> Verdict.fail(gettext("{$step} would not have run.", step: name), opts)
    end
  end

  @impl true
  def expects(%{step: id, called: true}), do: gettext("The step {$step} would run.", step: id)
  def expects(%{step: id}), do: gettext("The step {$step} would not run.", step: id)
end

defmodule MishkaAutomation.Evals.Check.Called.Options do
  @moduledoc "The options of `MishkaAutomation.Evals.Check.Called`: the `step`, by its key, and whether it would run."
  use GuardedStruct

  guardedstruct do
    field :step, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=120)"

    field :called, boolean(), default: true, derives: "validate(boolean)"
  end
end
