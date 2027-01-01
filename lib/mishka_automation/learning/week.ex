# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Week do
  @moduledoc """
  The numbers of "The learning loop, this week" on Checks and learning (#41, #338), counted over the
  last seven days on the page's site, or on every site for a master on All sites:

    * `steps`: the step runs of real runs, those of a sandbox try or an eval aside, and `checked`,
      those of them a check looked at (`MishkaAutomation.StepCheck`, #337);
    * `rejected`: the cards of real runs a person refused or sent back;
    * `proposed`: the lessons that came, and `waiting`, those the Lessons tab lists as
      proposed (`MishkaAutomation.Learning.Lessons`), whatever their age, and `retired`;
    * `from_repairs`: the lessons the lesson writer proposed from repairs, of runs and of coding tasks
      (`MishkaAutomation.LessonReview`), and `readers`, the real runs that read a lesson;
    * `approved`: the lessons a person let runs read;
    * `promoted`: the versions a person published in which a step asks its model something else than in the
      version before; the first version of a workflow is none;
    * `tried`: the drafts whose examples were asked before a publish (`MishkaAutomation.Evals.Publish`),
      one draft once however often it was asked, and `stopped`, those a gate stopped;
    * `versions`: the prompt versions that came, the `promoted` ones and the tried drafts that are not
      live;
    * `shadows`: the prompts that ran beside the live version (`MishkaAutomation.PromptShadow`), and
      `shadowing`, those that do now;
    * `shares`: the versions that took a share of the runs (`MishkaAutomation.VersionShare`), and
      `sharing`, those that do now;
    * `first`: the step runs a check looked at for the first time (round 1 of a series) and, as `passed`,
      those of them no check failed then; `repaired`, those of them whose failed check passed in a later
      round of the same series (`MishkaAutomation.Evals.Repairs`).

  `before` holds the same counts of the seven days before, of what came in them: `steps`, `rejected`,
  `proposed`, `approved`, `retired`, `repaired`, `from_repairs`, `readers`, `versions`, `tried`, `shadows`, `shares`,
  `promoted` and `first`.

  They are plain counts, as the Control room's are: whoever may open the page reads them, and a
  lesson's words are read apart, as the person (`MishkaAutomation.Resources.Checks.KnowledgeReach`).
  Eight aggregate reads and one of the week's tried drafts, whatever the site holds: `from_repairs` and `readers` take
  one each.
  """

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.{
    EvalRun,
    KnowledgeNote,
    KnowledgeRead,
    KnowledgeShareRequest,
    LessonReview,
    PromptShadow,
    StepCheck,
    StepRun,
    Version,
    VersionShare,
    Wait
  }

  alias MishkaAutomation.Evals.Provide
  alias MishkaAutomation.Learning.Lessons

  @typedoc "What `numbers/1` answers."
  @type t :: %{
          steps: non_neg_integer(),
          checked: non_neg_integer(),
          rejected: non_neg_integer(),
          proposed: non_neg_integer(),
          waiting: non_neg_integer(),
          approved: non_neg_integer(),
          versions: non_neg_integer(),
          tried: non_neg_integer(),
          stopped: non_neg_integer(),
          shadows: non_neg_integer(),
          shadowing: non_neg_integer(),
          shares: non_neg_integer(),
          sharing: non_neg_integer(),
          promoted: non_neg_integer(),
          retired: non_neg_integer(),
          from_repairs: non_neg_integer(),
          readers: non_neg_integer(),
          repaired: non_neg_integer(),
          first: first(),
          before: %{
            steps: non_neg_integer(),
            rejected: non_neg_integer(),
            proposed: non_neg_integer(),
            approved: non_neg_integer(),
            retired: non_neg_integer(),
            repaired: non_neg_integer(),
            from_repairs: non_neg_integer(),
            readers: non_neg_integer(),
            versions: non_neg_integer(),
            tried: non_neg_integer(),
            shadows: non_neg_integer(),
            shares: non_neg_integer(),
            promoted: non_neg_integer(),
            first: first()
          }
        }

  @typedoc "How many step runs were checked for the first time, and how many passed."
  @type first :: %{of: non_neg_integer(), passed: non_neg_integer()}

  # The name of a count of the week before, beside its own.
  @before %{
    steps: :steps_before,
    rejected: :rejected_before,
    proposed: :proposed_before,
    approved: :approved_before,
    retired: :retired_before,
    repaired: :repaired_before,
    from_repairs: :from_repairs_before,
    readers: :readers_before,
    shadows: :shadows_before,
    shares: :shares_before,
    promoted: :promoted_before,
    of: :of_before,
    passed: :passed_before
  }

  @came ~w(steps rejected proposed approved retired repaired from_repairs readers versions tried shadows shares promoted first)a

  @doc "The numbers for the page of `user`: their site's, or every site's for a master on All sites."
  @spec numbers(map()) :: t()
  def numbers(%{site_id: site_id} = user) do
    opts = [actor: user, tenant: site_id, authorize?: false]

    weeks =
      [
        lessons(opts),
        steps(site_id, opts),
        rejected(opts),
        approved(opts),
        from_repairs(opts),
        readers(opts),
        beside(PromptShadow, {:shadows, :shadowing}, opts),
        beside(Ash.Query.filter(VersionShare, not is_nil(version_id)), {:shares, :sharing}, opts)
      ]
      |> Enum.reduce(&Map.merge/2)
      |> Map.merge(prompts(promoted(site_id, opts), tried(opts)))

    weeks
    |> Map.new(fn
      {name, {this, _before}} -> {name, this}
      {name, now} -> {name, now}
    end)
    |> Map.put(:before, Map.new(@came, &{&1, elem(weeks[&1], 1)}))
  end

  # What came in the week, and in the one before, of `of`'s rows by the moment `at`.
  defp twice(name, of, at) do
    at = Ash.Expr.ref(at)

    [
      {name, :count, query: Ash.Query.filter(of, ^at > ago(7, :day))},
      {before(name), :count,
       query: Ash.Query.filter(of, ^at > ago(14, :day) and ^at <= ago(7, :day))}
    ]
  end

  # The counts of `twice/3`, side by side.
  defp pairs(counts, names),
    do:
      Enum.reduce(names, counts, fn name, counts ->
        {before, counts} = Map.pop!(counts, before(name))
        Map.update!(counts, name, &{&1, before})
      end)

  defp before(name), do: Map.fetch!(@before, name)

  defp lessons(opts) do
    KnowledgeNote
    |> Ash.Query.for_read(:engine_read, %{}, opts)
    |> Ash.Query.filter(kind == :lesson)
    |> Ash.aggregate!(
      [
        {:waiting, :count, query: Lessons.on(KnowledgeNote, :proposed)}
        | twice(:retired, Lessons.on(KnowledgeNote, :retired), :old_at) ++
            twice(:proposed, KnowledgeNote, :inserted_at)
      ],
      opts
    )
    |> pairs([:proposed, :retired])
  end

  defp from_repairs(opts) do
    LessonReview
    |> Ash.Query.for_read(:engine_read, %{}, opts)
    |> Ash.Query.filter(
      inserted_at > ago(14, :day) and kind in [:check, :coding] and came in [:new, :replaces]
    )
    |> Ash.aggregate!(twice(:from_repairs, LessonReview, :inserted_at), opts)
    |> pairs([:from_repairs])
  end

  defp readers(opts) do
    KnowledgeRead
    |> Ash.Query.for_read(:engine_read, %{}, opts)
    |> Ash.Query.filter(
      inserted_at > ago(14, :day) and outcome == :read and note.kind == :lesson and
        not run.sandbox
    )
    |> Ash.aggregate!(
      for {name, :count, of} <- twice(:readers, KnowledgeRead, :inserted_at) do
        {name, :count, [field: :run_id, uniq?: true] ++ of}
      end,
      opts
    )
    |> pairs([:readers])
  end

  defp prompts({promoted, promoted_before} = both, tried) do
    now = Enum.filter(tried, & &1.calculations.now)
    before = tried -- now

    %{
      versions: {promoted + drafts(now), promoted_before + drafts(before)},
      tried: {length(now), length(before)},
      stopped: Enum.count(now, & &1.calculations.stopped),
      promoted: both
    }
  end

  defp drafts(tried), do: Enum.count(tried, &(&1.state != :done))

  # A workflow whose prompts Prompt versions lists (`MishkaAutomation.Learning.Prompts.prompts/1`), so a number
  # leads to what it counts.
  defp listed(query),
    do:
      Ash.Query.filter(
        query,
        workflow.listed and workflow.state != :archived and
          workflow.live_version.ai_step_count > 0
      )

  # Those of the week and of the one before, and those that run now.
  defp beside(of, {all, now}, opts) do
    %{resource: resource} = query = Ash.Query.new(of)

    query
    |> Ash.Query.for_read(if(opts[:tenant], do: :read, else: :engine_read), %{}, opts)
    |> Ash.Query.filter(state == :running or inserted_at > ago(14, :day))
    |> listed()
    |> Ash.aggregate!(
      [
        {now, :count, query: Ash.Query.filter(resource, state == :running)},
        {all, :count,
         query: Ash.Query.filter(resource, state == :running or inserted_at > ago(7, :day))},
        {before(all), :count, query: Ash.Query.filter(resource, inserted_at <= ago(7, :day))}
      ],
      opts
    )
    |> pairs([all])
  end

  # A step that asks a model and is not in the version before as it is now, but was there.
  defp promoted(site_id, opts) do
    types = Provide.step_types()

    Version
    |> Ash.Query.for_read(if(site_id, do: :read, else: :read_any), %{}, opts)
    |> Ash.Query.filter(
      published_at > ago(14, :day) and ai_step_count > 0 and not candidate and
        fragment(
          """
          EXISTS (
            SELECT 1
            FROM mishka_automation_versions AS before,
              jsonb_array_elements(?->'steps') AS now,
              jsonb_array_elements(before.definition->'steps') AS was
            WHERE before.workflow_id = ? AND before.number = (
              SELECT max(live.number) FROM mishka_automation_versions AS live
              WHERE live.workflow_id = before.workflow_id AND live.number < ? AND NOT live.candidate
            ) AND now->>'type' = ANY(?)
              AND was->>'id' = now->>'id'
              AND (was->>'type', was->'settings') IS DISTINCT FROM (now->>'type', now->'settings')
          )
          """,
          definition,
          workflow_id,
          number,
          type(^types, {:array, :string})
        )
    )
    |> listed()
    |> Ash.aggregate!(twice(:promoted, Version, :published_at), opts)
    |> pairs([:promoted])
    |> Map.fetch!(:promoted)
  end

  # The newest run of each draft of the two weeks, by the fingerprint of what its models are sent; `now`
  # says that it is of this one.
  defp tried(opts) do
    EvalRun
    |> Ash.Query.for_read(:everywhere, %{}, opts)
    |> Ash.Query.filter(why == "publish" and state != :failed and inserted_at > ago(14, :day))
    |> Ash.Query.filter(
      suite.workflow.listed and suite.workflow.state != :archived and
        suite.workflow.live_version.ai_step_count > 0
    )
    |> Ash.Query.select([:id, :suite_id, :state])
    |> Ash.Query.calculate(:now, :boolean, expr(inserted_at > ago(7, :day)))
    |> Ash.Query.calculate(:mark, :string, expr(fragment("?->>'mark'", about)))
    |> Ash.Query.calculate(
      :stopped,
      :boolean,
      expr(fragment("jsonb_path_exists(?, '$.*.said \\? (@ == \"stop\")')", gates))
    )
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!(opts)
    |> Enum.uniq_by(&{&1.suite_id, &1.calculations.mark})
  end

  defp steps(site_id, opts) do
    StepRun
    |> Ash.Query.for_read(if(site_id, do: :read, else: :every_site), %{}, opts)
    |> Ash.Query.filter(inserted_at > ago(14, :day) and not run.sandbox)
    |> Ash.aggregate!(checks_of_steps(), opts)
    |> pairs([:steps, :repaired, :of, :passed])
    |> firsts()
  end

  defp checks_of_steps do
    week = Ash.Query.filter(StepRun, inserted_at > ago(7, :day))
    first = Ash.Query.filter(StepRun, exists(StepCheck, step_run_id == parent(id) and round == 1))

    passed =
      Ash.Query.filter(
        first,
        not exists(StepCheck, step_run_id == parent(id) and round == 1 and status == :fail)
      )

    repaired =
      Ash.Query.filter(
        first,
        exists(StepCheck, step_run_id == parent(id) and round == 1 and repaired)
      )

    [
      {:checked, :count,
       query: Ash.Query.filter(week, exists(StepCheck, step_run_id == parent(id)))}
    ] ++
      twice(:repaired, repaired, :inserted_at) ++
      twice(:steps, StepRun, :inserted_at) ++
      twice(:of, first, :inserted_at) ++ twice(:passed, passed, :inserted_at)
  end

  defp firsts(%{of: {of, of_before}, passed: {passed, passed_before}} = counts) do
    counts
    |> Map.drop([:of, :passed])
    |> Map.put(:first, {%{of: of, passed: passed}, %{of: of_before, passed: passed_before}})
  end

  defp rejected(opts) do
    Wait
    |> Ash.Query.for_read(:cards, %{}, opts)
    |> Ash.Query.filter(
      answered_at > ago(14, :day) and answer_kind in [:rejected, :changes] and not run.sandbox
    )
    |> Ash.aggregate!(twice(:rejected, Wait, :answered_at), opts)
    |> pairs([:rejected])
  end

  defp approved(opts) do
    KnowledgeShareRequest
    |> Ash.Query.for_read(:engine_read, %{}, opts)
    |> Ash.Query.filter(origin == :lesson and state == :approved and decided_at > ago(14, :day))
    |> Ash.aggregate!(twice(:approved, KnowledgeShareRequest, :decided_at), opts)
    |> pairs([:approved])
  end
end
