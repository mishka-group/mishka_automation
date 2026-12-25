# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Bench do
  @moduledoc """
  Who writes and who judges on a site, and how far the judge may be trusted (#333), as "Rules for a judge"
  shows it: the models of the jobs `writing` and `judge`, the judge's fallback, the site's rules
  (`MishkaAutomation.Evals.JudgeRules`), and of each rule the judge read marked answers for, its four counts
  (`MishkaAutomation.Evals.Record`) and what is missing before its word counts.

  A handful of reads whatever the number of rules: the jobs with their models, the last run of "Checks and
  judges", its suite, and what the judge prepares for a run.
  """

  alias MishkaAutomation.Evals.{Judged, JudgeRules, Record}
  alias MishkaAutomation.{EvalSuite, ModelJob}

  require Ash.Query

  @writer "writing"

  @typedoc "What a judge did with one rule, and where it did not say what a person said (`MishkaAutomation.Evals.Record.disagreed/2`)."
  @type read :: %{
          rule: String.t(),
          counts: Record.t(),
          proven?: boolean(),
          missing: String.t() | nil,
          disagreed: [map()]
        }

  @type t :: %{
          writer: String.t() | nil,
          judge: String.t() | nil,
          judge_id: String.t() | nil,
          fallback_id: String.t() | nil,
          rules: JudgeRules.t(),
          read: [read()],
          suite_id: String.t() | nil
        }

  @doc "The judge of `site_id` as the page shows it."
  @spec of(String.t()) :: t()
  def of(site_id) do
    jobs =
      ModelJob
      |> Ash.Query.load(:model)
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> Map.new(&{&1.job, &1})

    rules = JudgeRules.of(site_id)
    judge = jobs[Judged.job()]

    %{
      writer: named(jobs[@writer] || jobs["default"]),
      judge: named(judge),
      judge_id: judge && judge.model_id,
      fallback_id: judge && judge.fallback_id,
      rules: rules,
      read: read(site_id),
      suite_id: suite_id(site_id)
    }
  end

  defp named(nil), do: nil
  defp named(%{model: model}), do: model.name || model.model_id

  # By the judge as it is set now: what another judge said of the same answers is not its record.
  defp read(site_id) do
    judge = Judged.judge(site_id)

    site_id
    |> Record.verdicts()
    |> Enum.group_by(& &1["evidence"]["rule"])
    |> Enum.map(fn {rule, verdicts} ->
      standing = Judged.standing(judge, rule)

      Map.merge(standing, %{
        rule: rule,
        disagreed: Record.disagreed(verdicts, standing.version),
        unread: if(standing.counts == Record.none(), do: Record.unread(verdicts))
      })
    end)
    |> Enum.sort_by(&{is_nil(&1.missing), &1.rule})
  end

  defp suite_id(site_id) do
    EvalSuite
    |> Ash.Query.filter(subject == ^Record.subject() and kind == :part)
    |> Ash.Query.select([:id])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> then(&(&1 && &1.id))
  end
end
