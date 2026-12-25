# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.LessonTrialRecordedTest do
  @moduledoc """
  A proposed lesson tried on an example of its workflow (#338) with a real model, OpenCode Go's
  `deepseek-v4.1-flash`: a Generate step writes a product title, and the lesson says with which word
  it opens, a word nothing else in the prompt names. The answer of now is the stand-in's; the one with
  the lesson is the model's, and it follows the lesson, so the trial says it is better.

  Every run replays `test/fixtures/ai/opencode_go/openai_chat/lesson_trial.json` with no key and no
  network. A recording run (`mix mishka_automation.ai.record`) asks the model once and writes it
  again, scrubbed; it stops at $0.02.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals, only: [example!: 3, tried!: 1, workflow_suite!: 3]

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{Knowledge, KnowledgeNote}
  alias MishkaAutomation.Learning.Trial
  alias MishkaAutomation.Test.{AI, AIStandIn, GoGateway, Titles}

  @fixture "test/fixtures/ai/opencode_go/openai_chat/lesson_trial.json"
  @model "deepseek-v4.1-flash"
  @lesson "Open every product title with the word Fresh, then a colon."

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.02)
    :ok
  end

  setup :automation_site

  setup ctx do
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)
    plug_in("automation:models", GoGateway.Models)
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"

    stand_in =
      AI.stand_in!([
        {:text, "Blue ceramic mug, 300 ml", usage: %{in: 60, out: 10}},
        AI.recorded("OPENCODE_OPENAI_BASE_URL", "OPENCODE_API_KEY", @fixture)
      ])

    %{models: models} =
      AI.provider!(
        stand_in,
        [
          kind: "test.opencode_go",
          wire: :openai_chat,
          keys: [key],
          models: [@model],
          prices: %{@model => {"0.20", "0.80"}},
          session_header: "x-opencode-session",
          fallback: false,
          effort: :low
        ] ++ opts(ctx)
      )

    [job: "fast_cheap", model_id: models[@model].id, effort: :low]
    |> Kernel.++(opts(ctx))
    |> Generator.model_job()
    |> Generator.generate()

    :ok
  end

  test "a real model follows a lesson that is only tried, and the trial says so", ctx do
    settings = %{
      "job" => "fast_cheap",
      "prompt" => "Write one short title for this product of our shop: {{input.about}}",
      "max_tokens" => 2000
    }

    workflow =
      published_workflow!(
        [project_id: ctx.project.id, draft: Titles.draft("Product titles", settings)],
        opts(ctx)
      )

    suite = workflow_suite!(workflow, ctx.admin, tries: 1, bar: 90)

    example!(suite, "A mug",
      input: %{"start" => %{"about" => "a blue ceramic mug that holds 300 ml"}},
      expect: [{"rule.holds", %{path: "steps.write.output.text", texts: ["Fresh:"]}, must: true}]
    )

    given = %{
      memory_id: MishkaAutomation.Test.Knowledge.memory!(ctx.site).id,
      workflow_id: workflow.id,
      title: @lesson,
      text: @lesson,
      source: "From 2 answers people refused or sent back",
      about_workflow_id: workflow.id,
      about_step_id: "write",
      about_ask_id: "ask"
    }

    lesson =
      KnowledgeNote
      |> Ash.Changeset.for_create(:learn, given, tenant: ctx.site.id, authorize?: false)
      |> Ash.create!()

    :ok = Trial.due(DateTime.utc_now())
    assert %{state: :apart, why: "lesson"} = tried!(suite)
    assert %{line: line, cost: %Decimal{}} = Trial.of([lesson.id], ctx.site.id)[lesson.id]
    assert unmarked(line) =~ "With it: 1 is better."
  end
end
