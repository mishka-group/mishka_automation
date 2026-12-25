# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.OnSkill do
  @moduledoc """
  What the examples of the workflows that use a skill say of a new version of it, before that version is
  live (#334): the check a publish makes of a draft (`MishkaAutomation.Evals.Publish`), of each workflow
  whose running steps name the skill.

    * `look/2` says where the version stands: `parts`, one `t:MishkaAutomation.Evals.Publish.t/0` a
      workflow that has examples, with its `workflow`; and `state` and `said` of all of them together, the
      strongest answer first. No part means nothing can check it, so it goes live as it is.
    * `asking/2` is what a suite is asked for (`MishkaAutomation.EvalSuite :ask` with `skill` and
      `skill_version`), and `ask/3` asks each part that has no answer yet.
    * `refusal/3` is what going live must wait for, and `kept/2` what the version keeps: counts and the
      reason alone, since every site reads a global skill's versions and none may read another's names.
    * `standing/1` counts the last results of those workflows, for the skill's page.

  A skill that is off sends no rules, so no example can try it: it is not checked. At most 20 workflows
  are asked, the ones changed last; `more` counts the others, and with one of them the page says so.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Evals.{OnModel, Publish}
  alias MishkaAutomation.{EvalSuite, Scope, Skill, Workflow}

  @most 20
  @order [:stop, :not_checked, :warn, :open]
  @waiting [:running, :waits, :to_try]

  @typedoc "Where a version of a skill stands (`look/2`)."
  @type t :: %{
          state: :none | :off | :to_try | :waits | :running | :tried,
          said: Publish.said(),
          why: [String.t()],
          parts: [%{workflow: %{id: String.t(), name: String.t()}, look: Publish.t()}],
          more: non_neg_integer()
        }

  @doc """
  Where the version `number` of `skill` stands. Two queries, and for each workflow with examples up to
  seven more.
  """
  @spec look(Skill.t(), pos_integer()) :: t()
  def look(skill, number) do
    {suites, more} = suites(skill)

    parts =
      for {suite, workflow} <- suites,
          look = part(suite, skill, number),
          look.state != :nothing,
          do: %{workflow: Map.take(workflow, [:id, :name]), look: look}

    together(parts, more, skill)
  end

  defp together([], _more, _skill),
    do: %{state: :none, said: :open, why: [], parts: [], more: 0}

  defp together(parts, more, %{off_at: %DateTime{}}),
    do: %{state: :off, said: :not_checked, why: [], parts: parts, more: more}

  defp together(parts, more, _skill) do
    states = Enum.map(parts, & &1.look.state)
    said = Enum.find(@order, &(&1 in Enum.map(parts, fn part -> part.look.said end)))

    %{
      state: Enum.find(@waiting, :tried, &(&1 in states)),
      said: said,
      why: for(%{look: %{said: ^said, why: why}} <- parts, sentence <- why, do: sentence),
      parts: parts,
      more: more
    }
  end

  defp part(suite, %{off_at: %DateTime{}}, _number),
    do: %{Publish.untried(suite, []) | state: :to_try}

  defp part(suite, skill, number) do
    case OnModel.asked(suite, tried(skill, number)) do
      {:ok, %{"mark" => mark}, changed} -> Publish.stands(suite, mark, changed)
      nothing when nothing in [:same, :none] -> %{Publish.untried(suite, []) | state: :nothing}
      {:error, sentence} -> %{Publish.untried(suite, []) | why: [sentence]}
    end
  end

  defp tried(%{slug: slug}, number), do: %{"skills" => %{slug => number}}

  # The suites with an example, of the workflows whose steps name the skill, the one changed last first.
  defp suites(%{slug: slug, site_id: site_id}) do
    workflows =
      Workflow
      |> Ash.Query.for_read(:holding_skill, %{slug: slug}, tenant: site_id)
      |> Ash.Query.select([:id, :name])
      |> Ash.read!(authorize?: false, page: false)

    by_id = Map.new(workflows, &{&1.id, &1})
    order = workflows |> Enum.with_index() |> Map.new(fn {workflow, at} -> {workflow.id, at} end)

    EvalSuite
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false, tenant: site_id)
    |> Ash.Query.filter(workflow_id in ^Map.keys(by_id) and kind == :workflow and cases_count > 0)
    |> Ash.Query.load([:cases_count, :cases_changed_at, :last_run])
    |> Ash.read!(authorize?: false, page: false)
    |> Enum.sort_by(&order[&1.workflow_id])
    |> Enum.map(&{&1, by_id[&1.workflow_id]})
    |> Enum.split(@most)
    |> then(fn {suites, others} -> {suites, length(others)} end)
  end

  ## Asking

  @doc "What `suite` is asked for to try the version `number` of the skill `slug`, or the sentence of why there is nothing to try."
  @spec asking(EvalSuite.t(), String.t(), pos_integer()) :: {:ok, map()} | {:error, String.t()}
  def asking(suite, slug, number) do
    case OnModel.asked(suite, tried(%{slug: slug}, number)) do
      {:ok, asked, _changed} -> {:ok, asked}
      {:error, sentence} -> {:error, sentence}
      _same -> {:error, gettext("None of its steps uses this skill.")}
    end
  end

  @doc """
  Asks each part of `look` that was not tried yet, or is worth another try
  (`MishkaAutomation.Evals.Publish.again?/1`), to try the version `number` of `skill` as `actor`. The first refusal is the answer; the parts asked before it go on.
  """
  @spec ask(t(), Skill.t(), pos_integer(), map()) :: :ok | {:error, term()}
  def ask(look, skill, number, actor) do
    look.parts
    |> Enum.filter(&(&1.look.state == :to_try or Publish.again?(&1.look)))
    |> Enum.reduce_while(:ok, fn %{look: %{suite: suite}}, :ok ->
      case Scope.update(suite, :ask, %{skill: skill.slug, skill_version: number}, actor) do
        {:ok, _suite} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  ## Going live

  @doc """
  What going live at `look` must be told first, nil when it may go on: `unchecked: true` makes live what
  was not checked, and `anyway`, a reason of the site's owner or a master, what is stopped.
  """
  @spec refusal(t(), map(), map() | nil) :: String.t() | nil
  def refusal(%{state: :none}, _given, _actor), do: nil
  def refusal(%{said: said}, _given, _actor) when said in [:open, :warn], do: nil

  def refusal(%{said: :not_checked} = look, given, actor) do
    if not holds?(look) or given[:unchecked] == true or
         (reason?(given[:anyway]) and Publish.may_anyway?(actor)),
       do: nil,
       else: not_checked(look)
  end

  def refusal(%{said: :stop, why: why}, given, actor) do
    case {reason?(given[:anyway]), Publish.may_anyway?(actor)} do
      {true, true} ->
        nil

      {true, false} ->
        gettext(
          "The examples stop it. Only the site's owner or a master makes the version live anyway."
        )

      _no_reason ->
        gettext("The examples stop it. {$why}", why: Enum.join(why, " "))
    end
  end

  @doc "Whether what was not checked at `look` must be told first (`MishkaAutomation.Evals.Publish.holds?/1`). No query."
  @spec holds?(t()) :: boolean()
  def holds?(%{parts: parts}), do: Enum.any?(parts, &Publish.holds?(&1.look))

  defp reason?(reason), do: is_binary(reason) and String.trim(reason) != ""

  defp not_checked(%{state: :off}),
    do:
      gettext(
        "The skill is off, so no example can try it. Turn it on, or make the version live without the check."
      )

  defp not_checked(%{state: state}) when state in [:waits, :running],
    do:
      gettext(
        "The examples are being tried. Wait for them, or make the version live without the check."
      )

  defp not_checked(%{state: :tried, why: [_first | _rest] = why}),
    do: gettext("The examples could not check it. {$why}", why: Enum.join(Enum.uniq(why), " "))

  defp not_checked(_to_try),
    do:
      gettext(
        "The examples of the workflows that use it did not try this version yet. Try them, or make it live without the check."
      )

  @doc "What the version made live at `look` keeps of it, nil when nothing could check it."
  @spec kept(t(), map()) :: map() | nil
  def kept(%{state: :none}, _given), do: nil

  def kept(look, given) do
    %{
      "said" => to_string(look.said),
      "workflows" => length(look.parts)
    }
    |> Map.merge(anyway(look, given))
    |> Map.merge(look |> runs() |> sums())
  end

  defp anyway(%{said: said}, given) when said in [:stop, :not_checked] do
    if reason?(given[:anyway]),
      do:
        Map.reject(
          %{"anyway" => given[:anyway], "anyway_by" => given[:by_id]},
          &(elem(&1, 1) == nil)
        ),
      else: %{}
  end

  defp anyway(_goes_on, _given), do: %{}

  @doc "The runs that tried the version of `look`, one of each workflow it was tried in."
  @spec runs(t()) :: [MishkaAutomation.EvalRun.t()]
  def runs(look),
    do: for(%{look: %{state: :tried, run: %{state: :apart} = run}} <- look.parts, do: run)

  defp sums([]), do: %{}

  defp sums(runs),
    do:
      Map.new([:cases, :passing, :worse, :better, :no_result], fn key ->
        {to_string(key), Enum.sum_by(runs, &(Map.fetch!(&1, key) || 0))}
      end)

  ## Reading

  @doc """
  What the last results of the workflows that use `skill` count together: how many of their examples pass
  (`passing` of `cases`), and how many of those workflows (`parts`) were not tried yet (`untried`). Two
  queries.
  """
  @spec standing(%{
          :slug => String.t(),
          :site_id => String.t() | nil,
          optional(atom()) => term()
        }) :: %{
          parts: non_neg_integer(),
          untried: non_neg_integer(),
          passing: non_neg_integer(),
          cases: non_neg_integer()
        }
  def standing(skill) do
    {suites, _more} = suites(skill)
    runs = for {%{last_run: %{} = run}, _workflow} <- suites, do: run

    %{
      parts: length(suites),
      untried: length(suites) - length(runs),
      passing: Enum.sum_by(runs, & &1.passing),
      cases: Enum.sum_by(runs, & &1.cases)
    }
  end
end
