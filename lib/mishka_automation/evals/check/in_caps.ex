# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.InCaps do
  @moduledoc """
  The rule "It stops at its caps" (`rule.in_caps`): the step `step` made at most `calls` tool calls in at
  most `turns` turns, however many its model asked for. A call refused by the cap was not made.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.in_caps",
    label: "It stops at its caps",
    summary: "The step makes no more tool calls and turns than it may.",
    settings: MishkaAutomation.Evals.Check.InCaps.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: data}, %{step: id, calls: most, turns: most_turns}, _context) do
    Read.calls(data, id, fn calls ->
      made = Enum.count(calls, &(&1["state"] != "capped"))
      turns = get_in(data, ["steps", id, "output", "turns"]) || 0

      said =
        gettext("It made {$calls} tool calls in {$turns} turns.", calls: made, turns: turns)

      opts = [evidence: %{calls: made, asked: length(calls), turns: turns}]

      if made <= most and turns <= most_turns,
        do: Verdict.pass(said, opts),
        else: Verdict.fail(said, opts)
    end)
  end

  @impl true
  def expects(%{calls: calls, turns: turns}),
    do: gettext("At most {$calls} tool calls in {$turns} turns.", calls: calls, turns: turns)
end

defmodule MishkaAutomation.Evals.Check.InCaps.Options do
  @moduledoc "The options of `MishkaAutomation.Evals.Check.InCaps`: the `step`, by its key, and the most `calls` and `turns` it may make."
  use GuardedStruct

  guardedstruct do
    field :step, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=120)"

    field :calls, integer(), enforce: true, derives: "validate(integer, min_len=0, max_len=100)"
    field :turns, integer(), enforce: true, derives: "validate(integer, min_len=1, max_len=20)"
  end
end
