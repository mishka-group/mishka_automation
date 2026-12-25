# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsWorkflowTest do
  @moduledoc """
  A workflow's examples run as safe trials (#330), on "A URL to a draft blog post, with approval": the
  owner writes what a good draft has, runs the suite, and reads what came out. The model is the
  stand-in, answered by what it was asked; the blog and the net are the tests' own. Nothing is posted,
  saved or listed, the page is fetched once, and the cost is what Spend holds.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Factory}
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{Effect, EvalCase, Evals, KnowledgeNote, Run, RunEvent, Usage}
  alias MishkaAutomation.Test.{AI, BlogDesk, UrlToDraft}
  alias MishkaAutomationWeb.Evals.Words

  @title "steps.write.output.title"
  @text "steps.write.output.text"

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    :ok = BlogDesk.install!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: ctx.site.id
      )

    ctx = %{ctx | admin: admin}
    price = {"1", "5"}
    prices = %{"stand-in-small" => price, "stand-in-large" => price}
    ctx = Map.merge(ctx, UrlToDraft.models!(ctx.site, ctx.admin, prices))
    test = self()

    stub_net(fn conn ->
      send(test, {:fetched, conn.request_path})
      Plug.Conn.send_resp(conn, 200, page("Write to anna@kiln.shop for one."))
    end)

    workflow = UrlToDraft.made!(ctx)
    Map.merge(ctx, %{workflow: workflow, suite: workflow_suite!(workflow, ctx.admin)})
  end

  defp page(more),
    do:
      "<html><head><title>Blue mugs are back</title></head><body><h1>Blue mugs are back</h1><p>The blue mug is in stock again. #{more}</p></body></html>"

  # The model answers the facts and the draft, whichever is asked, `count` times.
  defp answers!(ctx, count, draft) do
    for _call <- 1..count//1 do
      AI.expect_call(
        ctx.stand_in,
        {:by,
         fn body ->
           if String.contains?(JSON.encode!(body), "last_draft"),
             do: {:text, JSON.encode!(draft.()), usage: %{in: 100, out: 50}},
             else:
               {:text,
                JSON.encode!(%{
                  title: "Blue mugs are back",
                  points: ["In stock"],
                  language: "en"
                }), usage: %{in: 100, out: 50}}
         end}
      )
    end
  end

  defp titles do
    %{
      "meta" => %{"name" => "Titles"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "main",
          "type" => "ai.generate",
          "name" => "Write a title",
          "settings" => %{"job" => "default", "prompt" => "A title about {{input.about}}"}
        },
        %{
          "id" => "post",
          "group" => "main",
          "type" => "cms.tool_call",
          "name" => "Make the post",
          "settings" => %{
            "tool" => "blog:blog_post:create",
            "args" => %{
              "title" => "{{steps.write.output.text}}",
              "slug" => "a-title",
              "content" => "<p>Mugs.</p>",
              "language" => "en",
              "status" => "draft"
            }
          }
        }
      ]
    }
  end

  defp good, do: %{title: "Blue mugs are back", text: "<p>The blue mug is back on Monday.</p>"}

  defp input(path), do: %{"start" => %{"url" => "http://93.184.215.14" <> path}}

  test "an example passes on every try, and nothing happened", %{suite: suite} = ctx do
    answers!(ctx, 6, &good/0)

    kase =
      example!(suite, "The mugs",
        input: input("/news/mugs"),
        expect: [
          {"rule.value", %{path: @title, op: "eq", value: "Blue mugs are back"}, must: true},
          {"rule.holds", %{path: @text, texts: ["monday"]}},
          {"rule.shape", %{step: "write"}},
          {"rule.called", %{step: "post"}},
          {"rule.holds", %{path: @text, texts: ["tuesday"]}}
        ]
      )

    said = Evals.at_most(suite)
    run = try!(suite, ctx.admin)
    assert %{state: :done, passing: 1, cases: 1, tries: 3, passed: true} = run

    # It cost no more than was said before it, and with the page read the next is said for less.
    assert Decimal.lt?(run.cost, said)
    assert Decimal.lt?(Evals.at_most(suite), said)
    result = assert_example(run, "The mugs", state: :pass)

    # The rule it may fail does, and is told.
    assert [%{"check" => "rule.holds", "must" => false} | _tries] =
             Enum.filter(result.verdicts, &(&1["status"] == "fail"))

    accepted = for %{"check" => "rule.accepts", "reason" => said} <- result.verdicts, do: said
    assert [_first, _second, _third] = accepted
    assert Enum.all?(accepted, &(&1 =~ ~r/would accept it\. .*only saving can tell/))

    # The page is asked once, kept with nobody's address in it, and read by the other tries.
    assert_received {:fetched, "/news/mugs"}
    refute_received {:fetched, _path}
    kept = Ash.get!(EvalCase, kase.id, opts(ctx)).kept
    assert kept["fetch"]["output"]["body"] =~ "person@example.com"
    refute inspect(kept) =~ "anna@"

    # What it cost is what Spend holds, on the line of Evals and on no workflow's.
    usage = Ash.read!(Usage, opts(ctx))
    assert length(usage) == 6
    assert Enum.all?(usage, &(&1.kind == :eval and is_nil(&1.workflow_id)))
    assert Decimal.equal?(run.cost, usage |> Enum.map(& &1.cost) |> Enum.reduce(&Decimal.add/2))
    assert Decimal.gt?(run.cost, 0)

    # Nothing is posted, noted, logged or left behind.
    assert BlogDesk.posts(ctx.site.id) == []
    everything = [tenant: ctx.site.id, authorize?: false]
    assert Ash.read!(KnowledgeNote, everything) == []
    assert Ash.read!(RunEvent, everything) == []
    assert Ash.read!(Run, everything) == []
    assert Ash.load!(ctx.workflow, [:run_count], opts(ctx)).run_count == 0
  end

  test "a title the blog refuses fails with the blog's own words and no rule for it", ctx do
    workflow =
      published_workflow!(
        [project_id: ctx.workflow.project_id, name: "Titles", draft: titles()],
        opts(ctx)
      )

    suite = workflow_suite!(workflow, ctx.admin, tries: 1)
    AI.expect_call(ctx.stand_in, {:text, String.duplicate("Blue ", 120)})

    example!(suite, "A long title",
      input: %{"start" => %{"about" => "mugs"}},
      expect: [{"rule.holds", %{path: "steps.write.output.text", texts: ["blue"]}}]
    )

    run = try!(suite, ctx.admin)
    refute run.passed

    result = assert_example(run, "A long title", state: :fail, check: "rule.accepts")
    assert verdict(result).reason =~ ~r/would refuse it: .*500/
    assert BlogDesk.posts(ctx.site.id) == []
  end

  test "a step that writes to a person is written down, also one that may run in a sandbox",
       ctx do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MessageSteps)
    ref = watch_telemetry([[:mishka_automation_test, :message_sent]])

    chat = %{
      "id" => "tell",
      "group" => "main",
      "type" => "test.message",
      "name" => "Tell the team",
      "sandbox" => %{"mode" => "run"},
      "settings" => %{"chat" => "team", "test_chat" => "test-room"}
    }

    mail = %{
      "id" => "mail",
      "group" => "main",
      "type" => "cms.send_email",
      "name" => "Mail them",
      "settings" => %{
        "to" => "shop@example.com",
        "subject" => "{{steps.write.output.text}}",
        "body" => "New mugs."
      }
    }

    draft = Map.update!(titles(), "steps", &(Enum.take(&1, 1) ++ [chat, mail]))
    where = [project_id: ctx.workflow.project_id, name: "Tells", draft: draft]
    workflow = published_workflow!(where, opts(ctx))
    suite = workflow_suite!(workflow, ctx.admin, tries: 1)
    AI.expect_call(ctx.stand_in, {:text, "Blue mugs"})

    example!(suite, "Tells them",
      input: %{"start" => %{"about" => "mugs"}},
      expect: [{"rule.holds", %{path: "steps.write.output.text", texts: ["mugs"]}}]
    )

    run = try!(suite, ctx.admin)
    result = assert_example(run, "Tells them", state: :pass)
    said = Enum.map_join(result.verdicts, " ", & &1["reason"])
    assert said =~ "The email has an address, a subject and a text."
    assert said =~ "this action cannot be tried without doing it"

    refute_received {[:mishka_automation_test, :message_sent], ^ref, _count, _sent}
    assert Ash.read!(Effect, tenant: ctx.site.id, authorize?: false) == []
  end

  test "an answer that changes from try to try is unsteady", ctx do
    turn = :counters.new(1, [])

    answers!(ctx, 6, fn ->
      :counters.add(turn, 1, 1)
      if :counters.get(turn, 1) == 2, do: %{good() | text: "<p>Soon.</p>"}, else: good()
    end)

    example!(ctx.suite, "Says when",
      input: input("/when"),
      expect: [{"rule.holds", %{path: @text, texts: ["Monday"]}, must: true}]
    )

    run = try!(ctx.suite, ctx.admin)
    assert run.unsteady == 1
    assert [_once] = run |> Words.said(ctx.suite) |> Enum.filter(&(&1 =~ "unsteady"))

    assert_example(run, "Says when",
      state: :unsteady,
      reason: "text does not hold \"Monday\"."
    )
  end
end
