# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Lessons do
  @moduledoc """
  The test kit of the lesson writer (`MishkaAutomation.Learning.Writer`), for Automation's suite and for a plugin that
  adds its own evidence (`MishkaAutomation.Events.lessons_evidence/0`):

      stand_in = AI.stand_in!()
      AI.provider!(stand_in, actor: admin, tenant: site.id)
      says!(stand_in, %{"does" => "new", "lesson" => "Close a file you opened."})

      {:ok, %{came: :new, note_id: id}} = Writer.review(repair(ctx))

  or as the site itself does it, from a run in which a check was repaired:

      {run, _workflow} = repaired_run!(Map.put(ctx, :stand_in, stand_in))
      says!(stand_in, %{"does" => "new", "lesson" => "Write two words."})
      [%{came: :new}] = taught!(run)

    * `repair/2`: a repaired check of the test's `:site` and `:project`, whose work read nothing from outside;
    * `repaired_run!/2`: an ended run whose step failed a check and passed it in the next round, which the lesson
      writer has not read yet, with its workflow;
    * `taught!/1`: has the lesson writer read `run`, and answers its reviews of it;
    * `says!/2`: what the model answers the next time it is asked;
    * `evidence/1`: what a lesson rests on, oldest first.
  """

  require Ash.Query

  alias MishkaAutomation.Learning.Repair
  alias MishkaAutomation.{LessonEvidence, LessonReview, Run, Workflow}
  alias MishkaAutomation.Test.{AI, AIStandIn, Engine, Evals, Factory}

  @short %{"check" => "rule.length", "options" => %{"path" => "output.text", "most" => 10}}

  @doc "A repaired check, see the moduledoc: of the repository `github.com/octo/shop` unless `given` says else."
  @spec repair(map(), map()) :: Repair.t()
  def repair(ctx, given \\ %{}) do
    {:ok, repair} =
      %{
        kind: :coding,
        site_id: ctx.site.id,
        project_id: ctx.project.id,
        repository_key: "github.com/octo/shop",
        check: "test",
        name: "Tests",
        failed_round: 1,
        passed_round: 2,
        about: "Guests see drafts in the feed",
        found: "The feed still holds a draft.",
        outside: false
      }
      |> Map.merge(given)
      |> Repair.builder()

    repair
  end

  @doc """
  Runs a step that writes a text of at most ten letters, as the `:admin` of the test's `:site` and `:project`, until the
  run is over: what the model of `:stand_in` writes first is too long, and after one fix round it is right.

  Options: `:texts`, what it writes in each round; `:workflow`, a published one to run again; `:draft`, another draft, whose
  step asks the model once a round; `:rounds`, the site's fix rounds (1).
  """
  @spec repaired_run!(map(), keyword()) :: {Run.t(), Workflow.t()}
  def repaired_run!(%{stand_in: stand_in, site: site} = ctx, opts \\ []) do
    as = [actor: ctx.admin, tenant: site.id]
    rounds = Keyword.get(opts, :rounds, 1)

    {:ok, _put} =
      MishkaCmsCore.Settings.put("automation.checks.fix_rounds", rounds, site_id: site.id)

    for text <- Keyword.get(opts, :texts, ["A long text about tea", "Green tea"]),
        do: AI.expect_call(stand_in, {:text, text})

    workflow =
      opts[:workflow] ||
        Factory.published_workflow!(
          %{project_id: ctx.project.id, draft: Keyword.get(opts, :draft, draft())},
          as
        )

    run = Factory.start_run!(%{workflow_id: workflow.id}, as)
    :ok = Engine.drain(except: [:knowledge_eval])
    {MishkaAutomation.get_run!(run.id, as), workflow}
  end

  defp draft,
    do: %{
      "meta" => %{"name" => "Write and check"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "write", "name" => "Write"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "write",
          "type" => "ai.generate",
          "name" => "Write",
          "settings" => %{"prompt" => "Write about tea."},
          "checks" => [@short]
        }
      ],
      "pipes" => []
    }

  @doc "Has the lesson writer read the ended `run`, as its own job does, and answers what it kept of it, oldest first."
  @spec taught!(Run.t()) :: [LessonReview.t()]
  def taught!(%{id: id, site_id: site_id}) do
    %{failure: 0} = Evals.drain!()

    LessonReview
    |> Ash.Query.filter(run_id == ^id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  @doc "`answer` is what the model of `stand_in` says the next time it is asked."
  @spec says!(AIStandIn.t(), map()) :: :ok
  def says!(stand_in, answer) do
    usual = %{"does" => "nothing", "lesson" => "", "of" => "", "why" => "It was a slip."}
    AI.expect_call(stand_in, {:object, Map.merge(usual, answer)})
  end

  @doc "What the lesson `note_id` of `site_id` rests on, oldest first."
  @spec evidence(%{note_id: String.t(), site_id: String.t()}) :: [LessonEvidence.t()]
  def evidence(%{note_id: note_id, site_id: site_id}) do
    LessonEvidence
    |> Ash.Query.filter(note_id == ^note_id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end
end
