# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.Outcome do
  @moduledoc """
  What a whole conformance test of one provider answered (`MishkaAutomation.AI.Conformance.run/2`):

    * `outcome`: `:passed` (every model it tested passed), `:failed` (one did not, or a step
      before the checks failed) or `:stopped` (the provider asked to slow down);
    * `sentence`: what a person reads, with no key in it;
    * `tested` and `passed`: how many models it tested and how many passed;
    * `results`: every check of every model (`MishkaAutomation.AI.Conformance.Result`).

  `row/2` is what the provider's row keeps (`MishkaAutomation.ModelProvider`'s `last_test`).
  """

  use GuardedStruct

  guardedstruct do
    field :outcome, atom(), enforce: true, derives: "validate(enum=Atom[passed::failed::stopped])"
    field :sentence, String.t(), enforce: true, derives: "validate(string, max_len=600)"
    field :tested, integer(), default: 0, derives: "validate(integer, min_len=0)"
    field :passed, integer(), default: 0, derives: "validate(integer, min_len=0)"
    field :results, list(struct()), default: [], derives: "validate(list)"
  end

  @doc "The outcome as its provider's row keeps it, ended at `at`: string keys, no results."
  @spec row(t(), DateTime.t()) :: map()
  def row(%__MODULE__{} = outcome, %DateTime{} = at),
    do: %{
      "outcome" => to_string(outcome.outcome),
      "sentence" => outcome.sentence,
      "tested" => outcome.tested,
      "passed" => outcome.passed,
      "ended_at" => DateTime.to_iso8601(at)
    }
end
