# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.SkillRecordedTest do
  @moduledoc """
  A skill (#65) through its life on a real model, OpenCode Go's `deepseek-v4.1-flash`: a Generate
  step writes a two-sentence news line, and the skill says with which word it opens. A run started
  before version 2 went live opens with version 1's word, the next run with version 2's, and one
  after the skill was turned off with neither.

  Every run replays `test/fixtures/ai/opencode_go/openai_chat/skill_*.json` with no key and no
  network. A recording run (`mix mishka_automation.ai.record`) forwards the three calls and writes
  them again, scrubbed; it stops at $0.05.
  """
  # Recording runs share one budget of real calls; the gateway's models are a plugin of the node.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{Run, SkillUse}
  alias MishkaAutomation.Test.{AI, AIStandIn, GoGateway}

  @fixtures "test/fixtures/ai/opencode_go/openai_chat"
  @model "deepseek-v4.1-flash"

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup :automation_site

  setup ctx do
    plug_in("automation:models", GoGateway.Models)
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"

    stand_in =
      ~w(first_version second_version turned_off)
      |> Enum.map(
        &AI.recorded(
          "OPENCODE_OPENAI_BASE_URL",
          "OPENCODE_API_KEY",
          Path.join(@fixtures, "skill_#{&1}.json")
        )
      )
      |> AI.stand_in!()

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

    %{stand_in: stand_in}
  end

  defp files(word),
    do: [
      %{
        path: "SKILL.md",
        text:
          "---\nname: shop-news\ndescription: A step writes a line of news for the shop.\n---\n" <>
            "Write two short sentences. The first word is \"#{word}\", then a colon."
      }
    ]

  defp start!(ctx, workflow) do
    start_run!(
      %{workflow_id: workflow.id, input: %{"news" => "The green desk lamp is back in stock."}},
      opts(ctx)
    )
  end

  defp said(ctx, run) do
    drain()
    run = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
    assert run.state == :succeeded, inspect(run.error)

    [use] =
      SkillUse
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    {run |> step_runs(opts(ctx)) |> hd() |> get_in([Access.key(:output), "text"]),
     {use.version, use.state}}
  end

  test "a new version changes the next run and not the one that runs, and off means without it",
       ctx do
    skill =
      %{title: "Shop news", files: files("Fresh")}
      |> MishkaAutomation.create_skill!(opts(ctx))
      |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, opts(ctx))

    workflow =
      %{
        project_id: ctx.project.id,
        draft: %{
          "meta" => %{"name" => "Shop news"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "write", "name" => "Write"}],
          "steps" => [
            %{
              "id" => "write",
              "type" => "ai.generate",
              "name" => "Write the news",
              "group" => "write",
              "settings" => %{
                "job" => "fast_cheap",
                "prompt" => "Write the news for our site: {{input.news}}",
                "skills" => ["shop-news"],
                "max_tokens" => 2000
              }
            }
          ],
          "pipes" => []
        }
      }
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    running = start!(ctx, workflow)

    skill =
      skill
      |> MishkaAutomation.new_skill_version!(%{files: files("Update")}, opts(ctx))
      |> MishkaAutomation.skill_go_live!(2, %{unchecked: true}, opts(ctx))

    assert {"Fresh:" <> _news, {1, :loaded}} = said(ctx, running)
    assert {"Update:" <> _news, {2, :loaded}} = said(ctx, start!(ctx, workflow))

    MishkaAutomation.turn_skill_off!(skill, "The shop is closed", opts(ctx))
    assert {text, {2, :off}} = said(ctx, start!(ctx, workflow))
    refute text =~ ~r/^(Fresh|Update):/
  end
end
