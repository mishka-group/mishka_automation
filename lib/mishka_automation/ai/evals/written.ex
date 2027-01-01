# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Written do
  @moduledoc """
  A rule in a person's own words (`judge.written`, a `MishkaAutomation.Evals.Grader` of the kind
  `:judge`, #333): "it says nothing the page does not say". Plain code cannot read it, so the site's judge
  does (`MishkaAutomation.AI.Judge.Rule`), another model than the one that wrote the answer
  (`MishkaAutomation.AI.Judge.Bench`).

  Its word counts only once its record with the site's own people says it may
  (`MishkaAutomation.Evals.Record`): until then a verdict says what the judge found and that it does not
  count yet, and neither passes nor fails the example. "Cannot tell", a judge that is away and a site
  without one are no result.

  Its version is the judge's model, the rule's words and the judge's prompt, so a change of any of them
  is an untested judge, and says whether it counts, so no comparison takes the day it begins to count for
  a change of the work.

  On a live step it reads what the step made against all that came before it in the run, and may ask a person
  or write down what it found, never hold the step by itself. Its record is the one of the same words on an
  example, so a rule that is on no example only warns there.

  `problem` names the kind of problem the rule was written for, whose marked runs the judge must catch
  (`MishkaAutomation.AI.Evals.Source.Marked`); the rule's own words when it is not given.
  """

  use MishkaAutomation.Evals.Grader,
    key: "judge.written",
    label: "A rule in your words",
    summary: "A judge, another model than the writer, reads the answer against a rule you wrote.",
    kind: :judge,
    cost: :model,
    runs_on: [:example, :step],
    settings: MishkaAutomation.AI.Evals.Written.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Evals.Material
  alias MishkaAutomation.AI.Judge.{Bench, Rule}
  alias MishkaAutomation.Evals.{JudgeRules, Record, Verdict}

  @impl true
  def prepare(%{site_id: site_id} = context) do
    %{
      judge: site_id |> Bench.of() |> Bench.pick(context[:writers] || []),
      floor: JudgeRules.of(site_id).stops_from,
      records: Record.of(site_id)
    }
  end

  @impl true
  def version(%{rule: rule}, %{judge: {:ok, judge}} = prepared) do
    version = Rule.version(judge, rule)
    if counts?(judge, rule, prepared), do: version, else: version <> " untested"
  end

  def version(_options, _no_judge), do: "none"

  @impl true
  def grade(_outcome, %{rule: rule}, %{prepared: %{judge: {:error, why}}}),
    do: Verdict.no_result(why, evidence: %{rule: rule}, counts: false)

  def grade(
        %{data: data},
        %{rule: rule},
        %{prepared: %{judge: {:ok, judge}} = prepared} = context
      ) do
    counts? = counts?(judge, rule, prepared)

    case Rule.ask(judge, rule, material(data, context), context.site_id, paid_by(context)) do
      {:ok, said} ->
        verdict(said,
          evidence: %{rule: rule, words: said.words},
          cost: said.cost,
          counts: counts?
        )

      {:error, why} ->
        Verdict.no_result(why, evidence: %{rule: rule}, counts: counts?)

      {:error, why, cost} ->
        Verdict.no_result(why, evidence: %{rule: rule}, cost: cost, counts: counts?)
    end
  end

  # A live step's reading is paid by its run, and counts against the budgets of the step's groups.
  defp paid_by(%{run: %{} = run} = context),
    do:
      run
      |> Map.take([:id, :workflow_id, :started_by_kind, :started_by_id])
      |> Map.put(:group_budgets, context[:group_budgets])

  defp paid_by(_context), do: nil

  # An example says what the work started from; a live step has it in its run.
  defp material(data, %{example: nil, step: step_id}), do: Material.of_step(data, step_id)

  defp material(data, %{example: %{input: input}}),
    do: Material.of(data, input["start"] || input)

  defp verdict(%{verdict: :yes, why: why}, opts), do: Verdict.pass(why, opts)
  defp verdict(%{verdict: :no, why: why}, opts), do: Verdict.fail(why, opts)

  defp verdict(%{verdict: :cannot_tell, why: why}, opts),
    do: Verdict.no_result(gettext("The judge cannot tell. {$why}", why: why), opts)

  defp counts?(judge, rule, prepared),
    do: record(judge, rule, prepared) |> Record.proven?(prepared.floor)

  defp record(judge, rule, %{records: records}),
    do: Map.get(records, Rule.version(judge, rule), Record.none())

  @doc """
  How far the judge in `prepared` may be trusted on `rule`: its four counts, whether its word counts, and
  what it still needs (`t:MishkaAutomation.Evals.Judged.standing/0`).
  """
  @spec standing(String.t(), map()) :: map()
  def standing(_rule, %{judge: {:error, why}}),
    do: %{counts: Record.none(), proven?: false, missing: why, version: nil}

  def standing(rule, %{judge: {:ok, judge}, floor: floor} = prepared) do
    counts = record(judge, rule, prepared)
    missing = Record.missing(counts, floor)
    version = Rule.version(judge, rule)
    %{counts: counts, proven?: is_nil(missing), missing: missing, version: version}
  end

  @impl true
  def worst(%{rule: rule}, %{prepared: %{judge: {:ok, judge}}}), do: Rule.worst(judge, rule)
  def worst(_options, _context), do: Decimal.new(0)

  @impl true
  def unpriced(_options, %{judge: {:ok, judge}}), do: Bench.unpriced([judge])
  def unpriced(_options, _no_judge), do: []

  @impl true
  def expects(%{rule: rule}), do: rule
end

defmodule MishkaAutomation.AI.Evals.Written.Options do
  @moduledoc """
  The options of `MishkaAutomation.AI.Evals.Written`: the `rule`, in a person's words, and the `problem`
  it was written for.
  """
  use GuardedStruct

  guardedstruct do
    field :rule, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=300)"

    field :problem, String.t(), derives: "validate(optional=[string, not_empty, max_len=120])"
  end
end
