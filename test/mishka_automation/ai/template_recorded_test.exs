# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.TemplateRecordedTest do
  @moduledoc """
  The template "A URL to a draft blog post, with approval" (#269) once end to end on a real model,
  OpenCode Go's `deepseek-v4.1-flash`: an ordinary product news page, written for this test and
  served by the net's stub, becomes a draft post after one approval.

  Every run replays `test/fixtures/ai/opencode_go/openai_chat/url_to_draft_*.json` with no key and
  no network. A recording run (`mix mishka_automation.ai.record`) forwards the two calls, one for
  the page's facts and one for the draft, and writes them again, scrubbed; it stops at $0.05. A
  third call finds no turn left.
  """
  # Recording runs share one budget of real calls; the blog and the net's stub are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.UrlToDraft
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{AI, AIStandIn, BlogDesk, GoGateway}

  @fixtures "test/fixtures/ai/opencode_go/openai_chat"
  @model "deepseek-v4.1-flash"
  @page """
  <!doctype html>
  <html lang="en">
  <head><title>The Fjord lamp now comes in green | Northlight Home</title></head>
  <body>
  <nav><a href="/">Home</a> <a href="/news">News</a> <a href="/contact">Contact</a></nav>
  <main>
  <h1>The Fjord lamp now comes in green</h1>
  <p>From 4 May the Fjord desk lamp is sold in moss green, next to the white and the black one.
  The price stays at 79 euros.</p>
  <h2>What is new</h2>
  <ul>
  <li>The foot is made of recycled aluminium and weighs 1.2 kg.</li>
  <li>The bulb can be changed without a tool.</li>
  <li>The cable is now 2 metres long, half a metre more than before.</li>
  </ul>
  <p>Lamps bought before May can be fitted with the longer cable. Our shops do this for free until
  the end of August.</p>
  </main>
  <footer>Northlight Home, a shop made up for a test.</footer>
  </body>
  </html>
  """

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup :set_req_test_to_shared

  setup do
    BlogDesk.install!()
    plug_in("automation:models", GoGateway.Models)
    site = create_site!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    base = [actor: admin, tenant: site.id]
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"

    stand_in =
      ["url_to_draft_facts.json", "url_to_draft_write.json"]
      |> Enum.map(
        &AI.recorded("OPENCODE_OPENAI_BASE_URL", "OPENCODE_API_KEY", Path.join(@fixtures, &1))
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
        ] ++ base
      )

    [job: "fast_cheap", model_id: models[@model].id, effort: :low]
    |> Kernel.++(base)
    |> Generator.model_job()
    |> Generator.generate()

    %{site: site, admin: admin, project: create_project!(base), stand_in: stand_in}
  end

  test "a page of product news becomes a draft post, on a real model's answers", ctx do
    page!(@page)
    run = run!(ctx, made!(ctx))
    assert run.state == :waiting

    %{"facts" => %{"output" => facts}, "write" => %{"output" => written}} = run.data["steps"]
    assert facts["title"] =~ "Fjord"
    assert facts["language"] == "en"
    assert Enum.any?(facts["points"], &(&1 =~ "79"))
    assert {facts["model"], written["model"]} == {@model, @model}
    assert written["title"] == facts["title"]

    draft = card!(ctx, run).decision["look"]["text"]
    assert draft == written["text"]
    assert draft =~ "<p>"
    assert draft =~ "79"
    assert draft =~ url()
    refute draft =~ "```"
    assert String.starts_with?(draft, "<p>")

    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded

    assert [%{status: :draft, language: "en", content: ^draft, title: title}] =
             BlogDesk.posts(ctx.site.id)

    assert title == written["title"]
  end
end
