# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Agrees do
  @moduledoc """
  Whether the judge says of a marked answer what the person said (`judge.agrees`, a
  `MishkaAutomation.Evals.Grader`, #333): the one check of the suite "Checks and judges". A good answer
  must be accepted, one that was not good for this reason must be caught.

  The judge is asked as `MishkaAutomation.AI.Evals.Written` asks it, with the same version, and is never
  told what the person said. A "cannot tell" is not the person's answer either, so it fails.
  """

  use MishkaAutomation.Evals.Grader,
    key: "judge.agrees",
    label: "The judge agrees with a person",
    summary: "The judge says of a marked answer what the person said.",
    kind: :judge,
    cost: :model,
    settings: MishkaAutomation.AI.Evals.Agrees.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Evals.Material
  alias MishkaAutomation.AI.Judge.{Bench, Rule}
  alias MishkaAutomation.Evals.Verdict

  @impl true
  def prepare(%{site_id: site_id}), do: Bench.of(site_id)

  @impl true
  def version(%{rule: rule, writers: writers}, bench) do
    case Bench.pick(bench, writers) do
      {:ok, judge} -> Rule.version(judge, rule)
      {:error, _why} -> "none"
    end
  end

  @impl true
  def grade(%{data: data}, %{rule: rule} = options, context) do
    evidence = %{rule: rule, person: options.person, person_said: options.said}

    with {:ok, judge} <- Bench.pick(context.prepared, options.writers),
         {:ok, said} <- Rule.ask(judge, rule, Material.of(data, data["start"]), context.site_id) do
      opts = [
        cost: said.cost,
        evidence: Map.merge(evidence, %{judge: to_string(said.verdict), words: said.words})
      ]

      if agrees?(options.person, said.verdict),
        do: Verdict.pass(said.why, opts),
        else: Verdict.fail(said.why, opts)
    else
      {:error, why} -> Verdict.no_result(why, evidence: evidence)
      {:error, why, cost} -> Verdict.no_result(why, evidence: evidence, cost: cost)
    end
  end

  defp agrees?("good", verdict), do: verdict == :yes
  defp agrees?("not_good", verdict), do: verdict == :no

  @impl true
  def worst(%{rule: rule, writers: writers}, %{prepared: bench}) do
    case Bench.pick(bench, writers) do
      {:ok, judge} -> Rule.worst(judge, rule)
      {:error, _why} -> Decimal.new(0)
    end
  end

  @impl true
  def unpriced(%{writers: writers}, bench) do
    case Bench.pick(bench, writers) do
      {:ok, judge} -> Bench.unpriced([judge])
      {:error, _why} -> []
    end
  end

  @impl true
  def expects(%{rule: rule, person: "good"}),
    do:
      gettext("A person called it good, so the judge must say it keeps \"{$rule}\".", rule: rule)

  def expects(%{rule: rule}),
    do:
      gettext("A person called it not good, so the judge must say it breaks \"{$rule}\".",
        rule: rule
      )
end

defmodule MishkaAutomation.AI.Evals.Agrees.Options do
  @moduledoc """
  The options of `MishkaAutomation.AI.Evals.Agrees`: the `rule`, what the `person` called the answer,
  what they `said` of it, and the ids of the models that wrote it (`writers`).
  """
  use GuardedStruct

  guardedstruct do
    field :rule, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=300)"

    field :person, String.t(),
      enforce: true,
      derives: "validate(enum=String[good::not_good])"

    field :said, String.t(), derives: "validate(optional=[string, max_len=2000])"
    field :writers, list(String.t()), default: [], derives: "validate(list, max_len=50)"
  end
end
