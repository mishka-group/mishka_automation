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
      proposed (`MishkaAutomation.Learning.Lessons`), whatever their age;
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
      `sharing`, those that do now.

  They are plain counts, as the Control room's are: whoever may open the page reads them, and a
  lesson's words are read apart, as the person (`MishkaAutomation.Resources.Checks.KnowledgeReach`).
  Six aggregate reads and one of the week's tried drafts, whatever the site holds.
  """

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.{
    EvalRun,
    KnowledgeNote,
    KnowledgeShareRequest,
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
          promoted: non_neg_integer()
        }

  @doc "The numbers for the page of `user`: their site's, or every site's for a master on All sites."
  @spec numbers(map()) :: t()
  def numbers(%{site_id: site_id} = user) do
    opts = [actor: user, tenant: site_id, authorize?: false]

    lessons =
      KnowledgeNote
      |> Ash.Query.for_read(:engine_read, %{}, opts)
      |> Ash.Query.filter(kind == :lesson)
      |> Ash.aggregate!(
        [
          {:proposed, :count, query: Ash.Query.filter(KnowledgeNote, inserted_at > ago(7, :day))},
          {:waiting, :count, query: Lessons.on(KnowledgeNote, :proposed)}
        ],
        opts
      )

    lessons
    |> Map.merge(steps(site_id, opts))
    |> Map.merge(%{rejected: rejected(opts), approved: approved(opts)})
    |> Map.merge(prompts(promoted(site_id, opts), tried(opts)))
    |> Map.merge(beside(PromptShadow, {:shadows, :shadowing}, opts))
    |> Map.merge(
      beside(Ash.Query.filter(VersionShare, not is_nil(version_id)), {:shares, :sharing}, opts)
    )
  end

  defp prompts(promoted, tried) do
    %{
      versions: promoted + Enum.count(tried, &(&1.state != :done)),
      tried: length(tried),
      stopped: Enum.count(tried, & &1.calculations.stopped),
      promoted: promoted
    }
  end

  # A workflow whose prompts Prompt versions lists (`MishkaAutomation.Learning.Prompts.prompts/1`), so a number
  # leads to what it counts.
  defp listed(query),
    do:
      Ash.Query.filter(
        query,
        workflow.listed and workflow.state != :archived and
          workflow.live_version.ai_step_count > 0
      )

  # Those of the week, and those that run now.
  defp beside(of, {all, now}, opts) do
    %{resource: resource} = query = Ash.Query.new(of)

    query
    |> Ash.Query.for_read(if(opts[:tenant], do: :read, else: :engine_read), %{}, opts)
    |> Ash.Query.filter(state == :running or inserted_at > ago(7, :day))
    |> listed()
    |> Ash.aggregate!(
      [{all, :count}, {now, :count, query: Ash.Query.filter(resource, state == :running)}],
      opts
    )
  end

  # A step that asks a model and is not in the version before as it is now, but was there.
  defp promoted(site_id, opts) do
    types = Provide.step_types()

    Version
    |> Ash.Query.for_read(if(site_id, do: :read, else: :read_any), %{}, opts)
    |> Ash.Query.filter(
      published_at > ago(7, :day) and ai_step_count > 0 and not candidate and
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
    |> Ash.count!(opts)
  end

  # The newest run of each draft, by the fingerprint of what its models are sent.
  defp tried(opts) do
    EvalRun
    |> Ash.Query.for_read(:everywhere, %{}, opts)
    |> Ash.Query.filter(why == "publish" and state != :failed and inserted_at > ago(7, :day))
    |> Ash.Query.filter(
      suite.workflow.listed and suite.workflow.state != :archived and
        suite.workflow.live_version.ai_step_count > 0
    )
    |> Ash.Query.select([:id, :suite_id, :state])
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
    |> Ash.Query.filter(inserted_at > ago(7, :day) and not run.sandbox)
    |> Ash.aggregate!(
      [
        {:steps, :count},
        {:checked, :count,
         query: Ash.Query.filter(StepRun, exists(StepCheck, step_run_id == parent(id)))}
      ],
      opts
    )
  end

  defp rejected(opts) do
    Wait
    |> Ash.Query.for_read(:cards, %{}, opts)
    |> Ash.Query.filter(
      answered_at > ago(7, :day) and answer_kind in [:rejected, :changes] and not run.sandbox
    )
    |> Ash.count!(opts)
  end

  defp approved(opts) do
    KnowledgeShareRequest
    |> Ash.Query.for_read(:engine_read, %{}, opts)
    |> Ash.Query.filter(origin == :lesson and state == :approved and decided_at > ago(7, :day))
    |> Ash.count!(opts)
  end
end
