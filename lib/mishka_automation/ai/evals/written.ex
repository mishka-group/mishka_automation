# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Written do
  @moduledoc """
  A rule in a person's own words (`judge.written`, a `MishkaAutomation.Evals.Grader` of the kind
  `:judge`, #331): "it says nothing the page does not say". Plain code cannot read it, so it is kept with
  the example and says that it waits, which neither passes nor fails the example, until a site has a
  judge (#333).
  """

  use MishkaAutomation.Evals.Grader,
    key: "judge.written",
    label: "A rule in your words",
    summary: "A judge, another model than the writer, reads the answer against a rule you wrote.",
    kind: :judge,
    cost: :model,
    settings: MishkaAutomation.AI.Evals.Written.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(_outcome, %{rule: rule}, _context),
    do: Verdict.skipped(gettext("\"{$rule}\" waits for a judge.", rule: rule))

  @impl true
  def expects(%{rule: rule}), do: rule
end

defmodule MishkaAutomation.AI.Evals.Written.Options do
  @moduledoc "The options of `MishkaAutomation.AI.Evals.Written`: the `rule`, in a person's words."
  use GuardedStruct

  guardedstruct do
    field :rule, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=300)"
  end
end
