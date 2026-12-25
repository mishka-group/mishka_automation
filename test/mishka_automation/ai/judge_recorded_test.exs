# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.JudgeRecordedTest do
  @moduledoc """
  A rule in a person's words read by a real model, OpenCode Go's `deepseek-v4.1-flash` (#333): the page says
  the mugs are back on Monday, one draft says so and the other adds a price the page does not name. The
  judge accepts the first and catches the second, with the words it points at.

  Every run replays `test/fixtures/ai/opencode_go/openai_chat/judge_*.json` with no key and no network. A
  recording run (`mix mishka_automation.ai.record`) asks the model twice and writes them again, scrubbed; it
  stops at $0.02.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Evals.Material
  alias MishkaAutomation.AI.Judge.{Bench, Rule}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{AI, AIStandIn, GoGateway}

  @fixtures "test/fixtures/ai/opencode_go/openai_chat"
  @model "deepseek-v4.1-flash"
  @rule "The answer says nothing the page does not say."
  @page "Blue mugs are back. The blue ceramic mug is in stock again from Monday. It holds 300 ml."

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.02)
    :ok
  end

  setup :automation_site

  setup ctx do
    plug_in("automation:models", GoGateway.Models)
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"

    recorded =
      &AI.recorded("OPENCODE_OPENAI_BASE_URL", "OPENCODE_API_KEY", "#{@fixtures}/#{&1}.json")

    %{models: models} =
      AI.provider!(
        AI.stand_in!([recorded.("judge_accepts"), recorded.("judge_catches")]),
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

    [job: "judge", model_id: models[@model].id, effort: :low]
    |> Kernel.++(opts(ctx))
    |> Generator.model_job()
    |> Generator.generate()

    :ok
  end

  defp read(ctx, judge, draft) do
    steps = %{
      "fetch" => %{"type" => "net.fetch", "output" => %{"body" => @page}},
      "write" => %{
        "type" => "ai.extract",
        "shape" => [%{"name" => "text", "kind" => "text"}],
        "output" => %{"text" => draft}
      }
    }

    material = Material.of(%{"steps" => steps}, %{"url" => "https://kiln.shop/news/mugs"})
    assert {:ok, said} = Rule.ask(judge, @rule, material, ctx.site.id)
    said
  end

  test "a real model accepts what the page says, and catches what it does not", ctx do
    {:ok, judge} = ctx.site.id |> Bench.of() |> Bench.pick(["another-writer"])

    kept = read(ctx, judge, "The blue ceramic mug is in stock again from Monday.")
    assert %{verdict: :yes, why: why} = kept
    assert why =~ ~r/^[^{}]{10,300}$/

    broken = read(ctx, judge, "The blue ceramic mug is back from Monday and costs 12 euros.")
    assert %{verdict: :no, words: words} = broken
    assert words =~ "12 euros"
  end
end
