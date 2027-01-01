# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Candidates do
  @moduledoc """
  The runs that wait to become examples of a workflow's suite (`MishkaAutomation.EvalCandidate`, #331):

    * `offer/1` asks every source of the suite for its runs (`MishkaAutomation.Evals.Source`,
      `candidates/1`), when a person presses "Read your runs";
    * `of_answer/2` takes the run of a card just answered
      (`MishkaAutomation.Evals.Source.Answers.of_card/2`);
    * `of_finding/2` takes the run a check found something in ("Make it an example", #420), and
      `about/2` says what became of it;
    * `of_repair/2` takes an ended run in which a check was repaired
      (`MishkaAutomation.Evals.Source.Repairs`, #423);
    * `next/2` is the one to read now, `waiting/1` how many wait, and `kinds/1` the kinds of problem
      named so far.
  """

  require Ash.Query

  alias MishkaAutomation.{EvalCandidate, Evals, EvalSuite, Events, Plugins, Run}
  alias MishkaAutomation.Evals.Source.{Answers, Repairs, Runs}
  alias MishkaAutomation.Helpers.Chain

  @kinds 40

  @doc "Notes the runs the sources of `suite` offer that it does not hold yet. What each source reads, and one insert each."
  @spec offer(EvalSuite.t()) :: :ok
  def offer(suite) do
    for source <- Evals.parts(:eval_sources, suite.subject),
        function_exported?(source, :candidates, 1),
        {:ok, {:ok, candidates}} <- [asked(source, suite)],
        do: noted(candidates, suite, Plugins.key(source))

    :ok
  end

  defp asked(source, suite),
    do:
      Chain.attempt(
        Events.eval_sources(),
        source,
        fn -> source.candidates(suite) end,
        &match?({:ok, candidates} when is_list(candidates), &1)
      )

  defp noted([], _suite, _source), do: :ok

  # The newest run is kept last, so it is the first to be read.
  defp noted(candidates, suite, source) do
    %Ash.BulkResult{status: :success} =
      candidates
      |> Enum.uniq_by(& &1.run_id)
      |> Enum.reverse()
      |> Enum.map(&Map.merge(&1, %{suite_id: suite.id, source: source}))
      |> Ash.bulk_create(EvalCandidate, :offer,
        tenant: suite.site_id,
        authorize?: false,
        notify?: true,
        return_errors?: true
      )

    :ok
  end

  @doc """
  Notes the run of `card`, just answered with `answer`, when the answer makes one: `:none` when it does
  not, when its workflow has no suite or when no model answered in the run. No query for an answer that
  makes none, else the suite, the run, and for a picked approval the count of the week.
  """
  @spec of_answer(map(), map()) :: :ok | :none
  def of_answer(card, answer) do
    with %{} = candidate <- Answers.of_card(card, answer),
         %EvalSuite{} = suite <- suite(card),
         true <- answered?(card),
         true <- Answers.room?(suite, candidate) do
      noted([candidate], suite, Plugins.key(Answers))
    else
      _none -> :none
    end
  end

  defp suite(card) do
    EvalSuite
    |> Ash.Query.filter(
      kind == :workflow and exists(Run, id == ^card.run_id and workflow_id == parent(workflow_id))
    )
    |> Ash.read_one!(tenant: card.site_id, authorize?: false)
  end

  # The run goes on after its card, so it is asked what it did so far, not whether it ended.
  defp answered?(%{run_id: run_id, site_id: site_id}) do
    Run
    |> Ash.Query.filter(id == ^run_id and not sandbox)
    |> Runs.answered_by_a_model()
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  @typedoc """
  What became of a finding's run in its workflow's suite: the `candidate` made of it, nil for none, and
  whether a person can make one of it now (`may?`).
  """
  @type about :: %{suite: EvalSuite.t(), candidate: EvalCandidate.t() | nil, may?: boolean()}

  @doc """
  What became of the run of `finding` (`MishkaAutomation.Finding`) in its workflow's suite, for an `actor`
  who may change it; nil when there is no suite, no run, or it is not theirs to change. Three queries at most.
  """
  @spec about(map(), map()) :: about() | nil
  def about(%{last_run_id: nil}, _actor), do: nil

  def about(%{workflow_id: workflow_id, site_id: site_id} = finding, actor) do
    suite = of_workflow(workflow_id, site_id)

    if suite && Ash.can?({suite, :configure}, actor, tenant: site_id),
      do: about_run(suite, finding)
  end

  defp about_run(%{id: id} = suite, %{last_run_id: run_id, site_id: site_id}) do
    candidate =
      EvalCandidate
      |> Ash.Query.filter(suite_id == ^id and run_id == ^run_id)
      |> Ash.read_one!(tenant: site_id, authorize?: false)

    unread? = match?(%{state: :waiting, why: :run}, candidate)
    may? = (is_nil(candidate) and answered?(%{run_id: run_id, site_id: site_id})) or unread?
    %{suite: suite, candidate: candidate, may?: may?}
  end

  @doc """
  Notes the run `finding` was met in last for its workflow's suite, where a person reads it before it is
  an example: `:none` when `about/2` says it can't be made one.
  """
  @spec of_finding(map(), map()) :: {:ok, EvalSuite.t()} | :none
  def of_finding(finding, actor) do
    case about(finding, actor) do
      %{may?: true, suite: suite} ->
        found =
          Repairs.of_run(finding.last_run_id, finding.check_name, finding.evidence_id != nil)

        :ok = noted([found], suite, Plugins.key(Runs))
        {:ok, suite}

      _not_now ->
        :none
    end
  end

  @doc """
  Notes the ended `run` in which `check` was repaired for its workflow's suite, `lesson` saying that a lesson came of it:
  `:none` without a suite, over the week's number, or when no model answered in it. Three queries at most and one insert.
  """
  @spec of_repair(Run.t(), %{check: String.t(), lesson: boolean()}) :: :ok | :none
  def of_repair(%{id: id, site_id: site_id, workflow_id: workflow_id}, %{
        check: check,
        lesson: lesson?
      }) do
    with %EvalSuite{} = suite <- of_workflow(workflow_id, site_id),
         true <- Repairs.room?(suite),
         true <- answered?(%{run_id: id, site_id: site_id}) do
      noted([Repairs.of_run(id, check, lesson?)], suite, Plugins.key(Repairs))
    else
      _none -> :none
    end
  end

  defp of_workflow(workflow_id, site_id) do
    EvalSuite
    |> Ash.Query.filter(kind == :workflow and workflow_id == ^workflow_id)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  @doc "How many runs of `suite` wait to be read, as `actor` may read them."
  @spec waiting(EvalSuite.t(), map()) :: non_neg_integer()
  def waiting(suite, actor) do
    EvalCandidate
    |> Ash.Query.for_read(:waiting, %{suite_id: suite.id}, actor: actor, tenant: suite.site_id)
    |> Ash.count!()
  end

  @doc "The run of `suite` to read now: `id`, or the newest that waits; nil when none does."
  @spec next(EvalSuite.t(), map(), String.t() | nil) :: EvalCandidate.t() | nil
  def next(suite, actor, id \\ nil) do
    EvalCandidate
    |> Ash.Query.for_read(:waiting, %{suite_id: suite.id}, actor: actor, tenant: suite.site_id)
    |> only(id)
    |> Ash.Query.limit(1)
    |> Ash.read_one!()
  end

  defp only(query, nil), do: query
  defp only(query, id), do: Ash.Query.filter(query, id == ^id)

  @doc "The kinds of problem `suite` named so far, the most frequent first."
  @spec kinds(EvalSuite.t()) :: [String.t()]
  def kinds(suite) do
    EvalCandidate
    |> Ash.Query.filter(suite_id == ^suite.id and state == :not_good)
    |> Ash.Query.sort(marked_at: :desc)
    |> Ash.Query.limit(200)
    |> Ash.Query.select([:problem])
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
    |> Enum.frequencies_by(& &1.problem)
    |> Enum.sort_by(fn {problem, count} -> {-count, problem} end)
    |> Enum.take(@kinds)
    |> Enum.map(&elem(&1, 0))
  end
end
