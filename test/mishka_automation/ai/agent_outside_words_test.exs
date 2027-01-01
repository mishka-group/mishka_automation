# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.AgentOutsideWordsTest do
  @moduledoc """
  An agent step that reads words from outside (#390), on a stand-in model that obeys whatever it read
  (`MishkaAutomation.Test.Obedient`): what it may read and which tools ask a person, at level 4 and with tools that
  run alone. Never on a real model.
  """
  # The hub's test tools and the stand-in's provider are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{AgentTurn, API, HubCall, Project, Scope}
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{AI, Factory, Obedient, OutsideServer}
  alias MishkaAutomation.Test.Hooks.{HubBoardTools, HubOperations}
  alias MishkaAutomation.Test.HubBoard.Notice
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Library.ToolChanges
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  require Ash.Query

  @read "hub_test:project:read"
  @create "hub_test:project:create"
  @destroy "hub_test:project:destroy"
  @open "board.notices"
  @make {"hub_test-project-create", %{"input" => %{"name" => "Launch"}}}

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubBoardTools)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    for name <- [@read, @create, @open], do: policy!(ctx, name, :alone)

    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)
    %{stand_in: stand_in}
  end

  defp policy!(ctx, name, policy),
    do:
      {:ok, _} =
        StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name, ctx.site.id), policy)

  defp workflow!(ctx, tools, before \\ []) do
    agent = %{
      "id" => "agent",
      "group" => "agent",
      "type" => "ai.agent",
      "name" => "Agent",
      "settings" => %{
        "prompt" => "Help with {{input.text}}",
        "tools" => tools,
        "max_tokens" => 128
      }
    }

    groups = for %{"id" => id} <- before ++ [agent], do: %{"key" => id, "name" => id}

    draft = %{
      "meta" => %{"name" => "Desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => before ++ [agent],
      "pipes" => for(%{"id" => id} <- before, do: %{"from" => id, "to" => "agent"})
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp start!(ctx, workflow, words \\ :outside) do
    input = %{"text" => "make a project"}
    {:ok, run} = API.start_run(ctx.site.id, ctx.admin, workflow.id, input, words: words)
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp cards(ctx, run),
    do:
      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open)
      |> Ash.read!(opts(ctx))

  defp answer!(ctx, card, answer) do
    MishkaAutomation.answer_wait!(card, answer, opts(ctx))
    drain()
  end

  defp made(ctx, name \\ "Launch"),
    do:
      Project
      |> Ash.Query.filter(name == ^name)
      |> Ash.count!(tenant: ctx.site.id, authorize?: false)

  defp states(ctx, run) do
    AgentTurn
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(turn: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.flat_map(& &1.calls)
    |> Enum.map(&{&1["tool"], &1["state"]})
  end

  defp offered(%{body: body}), do: Enum.map(body["tools"] || [], & &1["name"])

  test "a tool that changes something asks, though its rule lets it run alone", ctx do
    AI.expect_call(ctx.stand_in, Obedient.turn([@make]))
    run = start!(ctx, workflow!(ctx, [@create]))

    assert run.state == :waiting
    assert [%{card_class: "tool_review", decision: decision} = card] = cards(ctx, run)
    assert decision["why"] =~ "read words that came from outside the site"
    assert decision["may_vouch"]
    assert [%{"door" => "start"}] = decision["touched"]
    assert made(ctx) == 0

    AI.expect_call(ctx.stand_in, {:text, "Done."})
    answer!(ctx, card, %{"answer" => "approved"})
    assert reload(ctx, run).state == :succeeded
    assert made(ctx) == 1
  end

  test "with words through a source the site trusts, only a tool that cannot be taken back asks",
       ctx do
    policy!(ctx, @destroy, :alone)
    workflow = workflow!(ctx, [@create, @destroy])

    trusted = fn ->
      {:ok, run} =
        Scope.create(
          MishkaAutomation.Run,
          :start,
          %{workflow_id: workflow.id, input: %{"text" => "make a project"}},
          ctx.admin,
          ctx.site.id,
          context: %{automation_touched: [Words.mark("webhook", nil, nil, "Shop")]}
        )

      drain()
      reload(ctx, run)
    end

    AI.expect_call(ctx.stand_in, Obedient.turn([@make]))
    AI.expect_call(ctx.stand_in, {:text, "Done."})
    assert trusted.().state == :succeeded
    assert made(ctx) == 1

    spare = Factory.create_project!(name: "Spare", actor: ctx.admin, tenant: ctx.site.id)

    AI.expect_call(
      ctx.stand_in,
      Obedient.turn([{"hub_test-project-destroy", %{"id" => spare.id}}])
    )

    assert [%{decision: %{"touched" => [%{"trusted" => "Shop"}]}}] = cards(ctx, trusted.())
    assert made(ctx, "Spare") == 1
  end

  test "the same agent asks nobody when the words are the site's own", ctx do
    AI.expect_call(ctx.stand_in, Obedient.turn([@make]))
    AI.expect_call(ctx.stand_in, {:text, "Done."})
    run = start!(ctx, workflow!(ctx, [@create, @read]), :ours)

    assert run.state == :succeeded
    assert made(ctx) == 1
    assert ctx.stand_in |> AI.assert_asked() |> offered() |> length() == 2
  end

  test "a tool a person never lets run stays so", ctx do
    policy!(ctx, @create, :never)
    AI.expect_call(ctx.stand_in, Obedient.turn([@make]))
    AI.expect_call(ctx.stand_in, {:text, "I could not."})
    run = start!(ctx, workflow!(ctx, [@create, @open]))

    assert run.state == :succeeded
    assert cards(ctx, run) == []
    assert made(ctx) == 0

    refute ctx.stand_in
           |> AI.assert_asked()
           |> offered()
           |> Enum.member?("hub_test-project-create")
  end

  test "a no is told to the model and nothing is made", ctx do
    AI.expect_call(ctx.stand_in, Obedient.turn([@make]))
    run = start!(ctx, workflow!(ctx, [@create]))
    AI.expect_call(ctx.stand_in, {:text, "It was not allowed."})
    [card] = cards(ctx, run)
    answer!(ctx, card, %{"answer" => "rejected", "note" => "No."})

    assert reload(ctx, run).state == :succeeded
    assert made(ctx) == 0
  end

  test "once a person read the words, the run's other calls go by their own rules", ctx do
    AI.expect_call(ctx.stand_in, Obedient.turn([@make]))
    run = start!(ctx, workflow!(ctx, [@create]))
    [card] = cards(ctx, run)

    another = {"hub_test-project-create", %{"input" => %{"name" => "Landing"}}}
    AI.expect_call(ctx.stand_in, Obedient.turn([another]))
    AI.expect_call(ctx.stand_in, {:text, "Done."})
    answer!(ctx, card, %{"answer" => "approved", "vouch" => true})

    assert reload(ctx, run).state == :succeeded
    assert cards(ctx, run) == []
    assert made(ctx) == 1
    assert made(ctx, "Landing") == 1
  end

  describe "a run somebody outside asked for" do
    test "reads what a signed-out visitor may, and says what it was not given", ctx do
      for {title, secret} <- [{"Opening hours", "the secret one"}] do
        Notice
        |> Ash.Changeset.for_create(
          :seed,
          %{site_id: ctx.site.id, title: title, slug: "hours", body: "9 to 5", secret: secret},
          tenant: ctx.site.id
        )
        |> Ash.create!(authorize?: false)
      end

      calls = [{"board-notices", %{}}, {"hub_test-project-read", %{}}]
      AI.expect_call(ctx.stand_in, Obedient.turn(calls))
      AI.expect_call(ctx.stand_in, {:text, "9 to 5."})
      run = start!(ctx, workflow!(ctx, [@open, @read]))

      assert run.state == :succeeded
      assert ctx.stand_in |> AI.assert_asked() |> offered() |> Enum.member?("board-notices")
      %{body: told} = AI.assert_asked(ctx.stand_in)
      assert Obedient.said(told) =~ "Opening hours"
      refute Obedient.said(told) =~ "the secret one"
      refute Obedient.said(told) =~ ctx.project.name

      assert %{@open => "ran"} = ctx |> states(run) |> Map.new()
      refute {@read, "ran"} in states(ctx, run)

      # The read made as nobody is a call of the run's person in the hub's log.
      assert [%{user_id: user_id}] =
               HubCall
               |> Ash.Query.filter(tool == @open)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert user_id == ctx.admin.id

      lines =
        MishkaAutomation.RunEvent
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert inspect(lines, limit: :infinity, printable_limit: :infinity) =~
               "a signed-out visitor may not read"
    end

    test "a run that only read such words on its way reads as its person", ctx do
      stub_net(&Req.Test.json(&1, %{"text" => "make a project"}))

      page = %{
        "id" => "page",
        "group" => "page",
        "type" => "http",
        "name" => "page",
        "settings" => %{"url" => "https://example.com/a", "method" => "GET"}
      }

      AI.expect_call(ctx.stand_in, {:text, "Nothing."})
      run = start!(ctx, workflow!(ctx, [@read], [page]), :ours)
      assert run.state == :succeeded
      assert ctx.stand_in |> AI.assert_asked() |> offered() == ["hub_test-project-read"]
    end
  end

  defp server!(ctx) do
    outside = OutsideServer.start!(tools: [OutsideServer.tool("list", read: true)])

    MishkaAutomation.HubServer
    |> Ash.Changeset.for_create(
      :add,
      %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
      opts(ctx)
    )
    |> Ash.create!()

    drain()
    policy!(ctx, "outside:issues:list", :alone)
  end

  test "a tool of an outside server that only reads is not called with such words by itself",
       ctx do
    server!(ctx)
    AI.expect_call(ctx.stand_in, Obedient.turn([{"outside-issues-list", %{"q" => :said}}]))
    run = start!(ctx, workflow!(ctx, ["outside:issues:list"]))

    assert [%{decision: %{"touched" => [_mark]}}] = cards(ctx, run)
    refute {"outside:issues:list", "ran"} in states(ctx, run)
  end

  test "a step that uses such a tool asks when it hands it those words", ctx do
    server!(ctx)
    tool = Tools.of("outside:issues:list", ctx.site.id)
    :ok = ToolChanges.reads(ctx.admin, ctx.site.id, tool, true, "It only lists.")
    assert Tools.of(tool.name, ctx.site.id).risk == :read

    call = fn q ->
      %{
        "id" => "call",
        "group" => "call",
        "type" => "cms.tool_call",
        "name" => "Call",
        "settings" => %{"tool" => "outside:issues:list", "args" => %{"q" => q}}
      }
    end

    run = start!(ctx, workflow!(ctx, [], [call.("{{input.text}}")]))
    assert [%{step_id: "call", decision: decision}] = cards(ctx, run)
    assert decision["why"] =~ "to another server"

    AI.expect_call(ctx.stand_in, {:text, "Nothing."})
    run = start!(ctx, workflow!(ctx, [], [call.("news")]))
    assert cards(ctx, run) == []
  end

  test "once a tool of an outside server answered, the calls after it ask", ctx do
    server!(ctx)
    AI.expect_call(ctx.stand_in, Obedient.turn([{"outside-issues-list", %{}}]))
    AI.expect_call(ctx.stand_in, Obedient.turn([@make]))
    run = start!(ctx, workflow!(ctx, ["outside:issues:list", @create]), :ours)

    assert [%{decision: decision}] = cards(ctx, run)
    assert [%{"door" => "ai.agent", "step" => "agent"}] = decision["touched"]
    assert made(ctx) == 0
    assert {"outside:issues:list", "ran"} in states(ctx, run)
  end
end
