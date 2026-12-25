# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Source.Marked do
  @moduledoc """
  The answers people marked, as the judge's own examples (`judge.marked`, a
  `MishkaAutomation.Evals.Source`, #333) for the suite "Checks and judges".

  A rule is tested on the answers of its own suite: each one called good, which the judge must accept,
  and each one called not good for the problem the rule was written for, which it must catch. An answer
  that was wrong in another way says nothing of this rule and is left out, and so is one nobody could
  tell about.

  An example holds the answer without private details (`MishkaAutomation.Evals.OfRun`), so it stays when
  the run is cleaned away, and is read from its run once. It goes when its rule does. The newest
  100 of a rule and a mark are taken, and at most 100 new ones are read in one run.

  Two reads of the suites' rules and marks, one of the examples there are, and those of
  `MishkaAutomation.Evals.OfRun.read/1` for each new one.
  """

  use MishkaAutomation.Evals.Source,
    key: "judge.marked",
    label: "Answers your people marked",
    summary: "What your people called good and not good, for the judge to read again.",
    subjects: ["judge.marks"]

  require Ash.Query

  alias MishkaAutomation.AI.Evals.Material
  alias MishkaAutomation.{EvalCandidate, EvalCase}
  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.{Clean, Comparison, OfRun}
  alias MishkaAutomationWeb.Run.Words

  @key "judge.marked"
  @most 100
  @name 110

  @impl true
  def offer(suite) do
    case rules(suite.site_id) do
      [] -> {:ok, []}
      rules -> {:ok, offered(rules, suite)}
    end
  end

  @doc "The rules a judge reads on `site_id`: each once a suite, with the kind of problem it was written for."
  @spec rules(String.t()) :: [%{suite_id: String.t(), rule: String.t(), problem: String.t()}]
  def rules(site_id) do
    EvalCase
    |> Ash.Query.filter(fragment("?::text like '%judge.written%'", expect))
    |> Ash.Query.select([:suite_id, :expect])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.flat_map(&written/1)
    |> Enum.uniq_by(&{&1.suite_id, &1.rule})
  end

  defp written(%{suite_id: suite_id, expect: expect}) do
    for %{"check" => "judge.written", "options" => %{"rule" => rule} = options} <- expect,
        do: %{suite_id: suite_id, rule: rule, problem: options["problem"] || rule}
  end

  defp offered(rules, suite) do
    there = there(suite)
    {marked, runs} = marked(rules, suite.site_id, there)

    examples =
      for %{candidate: candidate} = mark <- marked,
          key = key(mark),
          example = there[key] || made(mark, runs[candidate.id], key),
          do: example

    gone =
      for {key, example} <- there,
          not Enum.any?(marked, &(key(&1) == key)),
          ruled?(example, rules),
          do: example

    examples ++ gone
  end

  # The examples it made before, by what they are of.
  defp there(suite) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id and source == @key)
    |> Ash.Query.select([:name, :input, :expect, :held])
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
    |> Map.new(&{&1.input["key"], Map.take(&1, [:name, :input, :expect, :held])})
  end

  defp ruled?(%{input: %{"suite" => suite_id, "rule" => rule}}, rules),
    do: Enum.any?(rules, &(&1.suite_id == suite_id and &1.rule == rule))

  defp ruled?(_example, _rules), do: false

  # Each marked answer beside each rule it says something of, and the runs of those not made yet.
  defp marked(rules, site_id, there) do
    candidates = candidates(rules, site_id)

    marked =
      for rule <- rules,
          {_state, of_rule} <-
            candidates |> Enum.filter(&about?(&1, rule)) |> Enum.group_by(& &1.state),
          candidate <- Enum.take(of_rule, @most),
          do: %{rule: rule, candidate: candidate}

    runs =
      marked
      |> Enum.reject(&is_map_key(there, key(&1)))
      |> Enum.map(& &1.candidate)
      |> Enum.uniq_by(& &1.id)
      |> Enum.take(@most)
      |> Map.new(&{&1.id, OfRun.read(&1)})

    {marked, runs}
  end

  defp candidates(rules, site_id) do
    suites = rules |> Enum.map(& &1.suite_id) |> Enum.uniq()

    EvalCandidate
    |> Ash.Query.filter(suite_id in ^suites and state in [:good, :not_good])
    |> Ash.Query.sort(marked_at: :desc)
    |> Ash.Query.limit(@most * 20)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp about?(%{suite_id: id, state: :good}, %{suite_id: id}), do: true
  defp about?(%{suite_id: id, problem: problem}, %{suite_id: id, problem: problem}), do: true
  defp about?(_candidate, _rule), do: false

  defp key(%{rule: %{rule: rule}, candidate: %{id: id, state: state}}),
    do: Comparison.key({id, state, rule})

  defp made(%{rule: %{rule: rule, suite_id: suite_id}, candidate: candidate}, {:ok, read}, key) do
    number = Words.number(read.candidate.run)
    said = read.said || clean(candidate.reason, read) || candidate.problem

    %{
      name: name("#{number} · #{rule}", key),
      input: %{
        "key" => key,
        "of" => answer(read) || "#{number} · #{rule}",
        "suite" => suite_id,
        "rule" => rule,
        "start" => read.input["start"],
        "steps" => read.data["steps"]
      },
      expect: [
        %{
          check: "judge.agrees",
          options: %{
            "rule" => rule,
            "person" => to_string(candidate.state),
            "said" => said,
            "writers" => OfRun.writers(read.data)
          },
          must: true
        }
      ]
    }
  end

  defp made(_mark, _unread, _key), do: nil

  # Two long rules may begin alike, so a name that is cut says which example it is.
  defp name(name, key) do
    case String.length(name) > @name do
      true -> String.slice(name, 0, @name) <> "… " <> String.slice(key, 0, 6)
      false -> name
    end
  end

  # How the answer the judge reads begins, for the list of examples.
  defp answer(read) do
    case Material.of(read.data, read.input["start"]).answer do
      [{_step, text} | _more] -> Read.short(text)
      [] -> nil
    end
  end

  # What the person wrote as they marked it, without private details; nothing when it cannot be cleaned.
  defp clean(nil, _read), do: nil

  defp clean(reason, read) do
    case Clean.value(reason, %{site_id: read.candidate.site_id, people: read.people}) do
      {:ok, reason} -> reason
      {:error, _cleaner} -> nil
    end
  end
end
