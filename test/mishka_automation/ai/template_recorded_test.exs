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

  "Ask for changes" is recorded the same way on two public pages, `example.com` and IANA's page on
  the example domains: a note about the title alone, then one about the text alone, and one about
  both. A note that asks for a sentence the page does not hold is recorded in a second round, and once
  more after an answer that changed nothing (that answer is a replay of the last draft in every run).
  A recording run reads the page itself; a replay needs none of its words.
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

  setup ctx do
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
      ctx
      |> Map.get(:calls, ["facts", "write"])
      |> Enum.map(&turn/1)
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

  defp turn({:replayed, call}), do: {:recorded, fixture(call)}

  defp turn(call),
    do: AI.recorded("OPENCODE_OPENAI_BASE_URL", "OPENCODE_API_KEY", fixture(call))

  defp fixture(call), do: Path.join(@fixtures, "url_to_draft_#{call}.json")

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

  describe "a note on a real page's draft changes what it names and keeps the rest:" do
    # The page's own words in a recording run; the recorded facts hold what a replay needs of it.
    defp public_page!(address) do
      case AI.recording?() do
        true -> address |> Req.get!() |> Map.fetch!(:body) |> page!()
        false -> page!("<p>A page about the example domains.</p>")
      end
    end

    # The title and the text the run's open card shows a person.
    defp shown(ctx, run) do
      card = card!(ctx, run)
      {card.title, card.decision["look"]["text"]}
    end

    @tag calls: ["iana_facts", "iana_write", "iana_title", "iana_text"]
    test "the title alone, then the text alone", ctx do
      public_page!("https://www.iana.org/help/example-domains")
      run = run!(ctx, made!(ctx), "https://www.iana.org/help/example-domains")
      {first, text} = shown(ctx, run)

      run = answer!(ctx, run, changes("Change the title to: Example Domains, explained"))
      assert shown(ctx, run) == {"Example Domains, explained", text}
      assert first != "Example Domains, explained"

      note = "End the text with one more sentence: Thank you for reading."
      run = answer!(ctx, run, changes(note))
      assert {"Example Domains, explained", longer} = shown(ctx, run)
      assert longer =~ "Thank you for reading."
      assert String.jaro_distance(longer, text) > 0.8

      assert answer!(ctx, run, %{"answer" => "approved"}).state == :succeeded

      assert [%{title: "Example Domains, explained", content: ^longer}] =
               BlogDesk.posts(ctx.site.id)
    end

    @line_note "add one last sentence that says this page is a test"
    @line "<p>This page is a test.</p>"

    @tag calls: ["iana_facts", "iana_write", "iana_title", "iana_line"]
    test "a last sentence the page does not hold, in the second round", ctx do
      public_page!("https://www.iana.org/help/example-domains")
      run = run!(ctx, made!(ctx), "https://www.iana.org/help/example-domains")
      run = answer!(ctx, run, changes("Change the title to: Example Domains, explained"))
      {title, text} = shown(ctx, run)

      run = answer!(ctx, run, changes(@line_note))
      assert {^title, longer} = shown(ctx, run)
      assert longer =~ @line
      assert longer |> String.replace(@line, "") |> plain_text() == plain_text(text)
    end

    @tag calls: ["iana_facts", "iana_write", {:replayed, "iana_write"}, "iana_again"]
    test "the same sentence, asked for again after an answer that changed nothing", ctx do
      public_page!("https://www.iana.org/help/example-domains")
      run = run!(ctx, made!(ctx), "https://www.iana.org/help/example-domains")
      {title, text} = shown(ctx, run)

      run = answer!(ctx, run, changes(@line_note))
      assert {^title, longer} = shown(ctx, run)
      assert longer =~ @line
      assert longer |> String.replace(@line, "") |> plain_text() == plain_text(text)
    end

    defp plain_text(html),
      do: html |> String.replace(~r/<[^>]*>/, " ") |> String.split() |> Enum.join(" ")

    @tag calls: ["example_facts", "example_write", "example_both"]
    test "the title and the text at once", ctx do
      public_page!("https://example.com/")
      run = run!(ctx, made!(ctx), "https://example.com/")
      {_first, text} = shown(ctx, run)

      note =
        "Change the title to: A domain for your examples. And end the text with: Thank you for reading."

      run = answer!(ctx, run, changes(note))
      assert {"A domain for your examples" <> _dot, longer} = shown(ctx, run)
      assert longer =~ "Thank you for reading."
      assert String.jaro_distance(longer, text) > 0.8
    end
  end
end
