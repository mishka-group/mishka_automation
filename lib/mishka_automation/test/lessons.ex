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

    * `repair/2`: a repaired check of the test's `:site` and `:project`, whose work read nothing from outside;
    * `says!/2`: what the model answers the next time it is asked;
    * `evidence/1`: what a lesson rests on, oldest first.
  """

  require Ash.Query

  alias MishkaAutomation.Learning.Repair
  alias MishkaAutomation.LessonEvidence
  alias MishkaAutomation.Test.{AI, AIStandIn}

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
