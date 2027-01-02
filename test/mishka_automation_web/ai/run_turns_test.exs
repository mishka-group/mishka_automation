# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.RunTurnsTest do
  @moduledoc """
  One run's Turns tab (#260, `MishkaAutomationWeb.AI.Run.Turns`): an agent step's turns, each
  with its calls and what it cost, a turn that waits on a card, and the next turn drawn live once
  the card is answered; a call whose end is not known says so in plain words, to a site admin and
  a master; a step that is not an agent says so.
  """
  # serve_localhost!/1 caches the master site for the node; the step types, the hub's test tools
  # and the stand-in's provider are plugins on global events.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.AI.StepType.Agent.Review
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.AI.Run.Turns
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @root "/admin/dashboard/automation/runs/"

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    for {name, policy} <- [{"hub_test:project:read", :alone}, {"hub_test:project:create", :ask}],
        do: {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name), policy)

    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)
    %{stand_in: stand_in}
  end

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Agent desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "agent", "name" => "agent"}, %{"key" => "done", "name" => "done"}],
      "steps" => [
        %{
          "id" => "agent",
          "group" => "agent",
          "type" => "ai.agent",
          "name" => "Agent",
          "settings" => %{
            "prompt" => "Make a project named Launch.",
            "tools" => ["hub_test:project:read", "hub_test:project:create"],
            "max_tokens" => 128
          }
        },
        %{
          "id" => "done",
          "group" => "done",
          "type" => "flow.log",
          "name" => "Done",
          "settings" => %{"message" => "Done"}
        }
      ],
      "pipes" => [%{"from" => "agent", "to" => "done"}]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    run
  end

  test "a turn waiting on a card, then the next turn drawn live once it is answered", ctx do
    AI.expect_call(
      ctx.stand_in,
      {:tool_calls,
       [
         {:text, "Let me look first."},
         {"hub_test-project-read", %{}},
         {"hub_test-project-create", %{"input" => %{"name" => "Launch"}}}
       ]}
    )

    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?tab=ai.turns&step=agent")

    assert has_element?(view, "[data-testid=run-turn]", "Let me look first.")
    assert has_element?(view, "[data-testid=run-turn-call]", "hub_test:project:read")
    assert has_element?(view, "[data-testid=run-turn-call]", "hub_test:project:create")
    assert has_element?(view, "[data-testid=run-turn-spent]")
    assert has_element?(view, "[data-testid=run-turn-by-model]")
    assert has_element?(view, "[data-testid=run-turn-by-time]", ~r/\d\d:\d\d/)

    [card] =
      ctx
      |> opts()
      |> MishkaAutomation.list_waits!()
      |> Enum.filter(&(&1.run_id == run.id and &1.state == :open))

    AI.expect_call(ctx.stand_in, {:text, "Made the project Launch."})
    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()

    assert render(view) =~ "Made the project Launch."
    assert view |> element("[data-testid=run-turns]") |> render() |> count_turns() == 2
  end

  test "a turn whose model is asked says it waits, as the page opens and as it goes on", ctx do
    AI.expect_call(ctx.stand_in, {:hold, {:tool_call, "hub_test-project-read", %{}}})
    AI.expect_call(ctx.stand_in, {:hold, {:text, "Read them."}})
    waiting = "[data-testid=run-turn-calling]"

    jobs = Task.async(fn -> run!(ctx) end)
    assert_receive {:ai_stand_in_held, _port, first}
    [%{run_id: id}] = Ash.read!(MishkaAutomation.AgentTurn, opts(ctx))
    {:ok, view, _html} = live(ctx.conn, @root <> id <> "?tab=ai.turns&step=agent")
    assert has_element?(view, waiting, words("Turn 1: waiting for the model"))

    AIStandIn.release(first)
    assert_receive {:ai_stand_in_held, _port, second}
    assert view |> settled() |> has_element?(waiting, words("Turn 2: waiting for the model"))
    assert has_element?(view, "[data-testid=run-turn-call]", "hub_test:project:read")

    AIStandIn.release(second)
    Task.await(jobs)
    assert view |> settled() |> render() =~ "Read them."
    refute has_element?(view, waiting)
  end

  test "a secret in a call's arguments and answer is hidden, on the turn and on its card", ctx do
    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "hub_test-project-create",
       %{"input" => %{"name" => "Launch", "api_key" => "sk-asked"}}}
    )

    run = run!(ctx)
    {:ok, view, html} = live(ctx.conn, @root <> run.id <> "?tab=ai.turns&step=agent")

    refute html =~ "sk-asked"
    assert has_element?(view, "[data-testid=run-turn-call]", ~s("api_key":"[hidden]"))

    asked = %{
      "tool" => "shop:order:send",
      "arguments" => %{"api_key" => "sk-asked", "to" => "me"}
    }

    settings = %{answered_by: [], timeout_hours: nil}
    card = Review.decision([asked], 1, settings, %{actor: ctx.admin})
    refute inspect(card) =~ "sk-asked"
    assert "To: me\nApi key: [hidden]\nHidden here: Api key." <> _why = card.body
    assert card.look["code"] =~ ~s("to": "me")

    [turn] = Ash.read!(MishkaAutomation.AgentTurn, opts(ctx))
    [call] = turn.calls
    answer = ~s({"token":"t0k-answered","tokens_in":12})
    Ash.Seed.update!(turn, %{calls: [Map.put(call, "result", answer)]})

    {:ok, view, html} = live(ctx.conn, @root <> run.id <> "?tab=ai.turns&step=agent")
    refute html =~ "t0k-answered"
    assert has_element?(view, "[data-testid=run-turn-call]", ~s("tokens_in":12))
  end

  test "a call that was started and never ended says it may have run, to a site admin and a master",
       ctx do
    AI.expect_call(ctx.stand_in, {:tool_call, "hub_test-project-read", %{}})
    AI.expect_call(ctx.stand_in, {:text, "I stopped there."})
    run = run!(ctx)

    [first, _second] =
      MishkaAutomation.AgentTurn |> Ash.read!(opts(ctx)) |> Enum.sort_by(& &1.turn)

    calls = Enum.map(first.calls, &%{&1 | "state" => "uncertain"})
    Ash.Seed.update!(first, %{calls: calls})

    for user <- [ctx.admin, create_user_with_permissions!(["admin:dashboard:*"])] do
      {:ok, view, _html} =
        build_conn_for_host()
        |> log_in(user)
        |> live(@root <> run.id <> "?tab=ai.turns&step=agent")

      assert has_element?(
               view,
               "[data-testid=run-turn-call]",
               "the run stopped here: it may have run"
             )
    end
  end

  test "a person of the site reads the turns of the runs of their projects only", ctx do
    AI.expect_call(ctx.stand_in, {:text, "Nothing to do."})
    run = run!(ctx)

    person =
      create_admin("person#{System.unique_integer([:positive])}@example.com", ctx.site.id, [
        "admin:dashboard:automation:workflow",
        "admin:dashboard:automation:run"
      ])

    of_step = %{run_id: run.id, step_id: "agent"}

    read = fn ->
      person_opts = [actor: person, tenant: ctx.site.id]

      {Ash.read!(MishkaAutomation.AgentTurn, person_opts),
       MishkaAutomation.AgentTurn
       |> Ash.Query.for_read(:of_step, of_step, person_opts)
       |> Ash.read!()}
    end

    assert read.() == {[], []}

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: person.id, role: :viewer},
      opts(ctx)
    )

    assert {[%{text: "Nothing to do."}], [%{text: "Nothing to do."}]} = read.()
    assert [_turn] = Ash.read!(MishkaAutomation.AgentTurn, opts(ctx))
  end

  test "a tool its model was not given is said above the turns, and where none is left", ctx do
    {:ok, rule} =
      MishkaAutomation.block_step("hub_test:project:create", "A person does it.", opts(ctx))

    AI.expect_call(ctx.stand_in, {:text, "Nothing to do."})
    run = run!(ctx)
    path = @root <> run.id <> "?tab=ai.turns&step=agent"

    for user <- [ctx.admin, create_user_with_permissions!(["admin:dashboard:*"])] do
      {:ok, view, _html} = build_conn_for_host() |> log_in(user) |> live(path)
      assert has_element?(view, "[data-testid=run-turns-left-out]", "hub_test:project:create")
      assert has_element?(view, "[data-testid=run-turn]", "Nothing to do.")
    end

    {:ok, _rule} = MishkaAutomation.block_step("hub_test:*", "A person does it.", opts(ctx))
    run = run!(ctx)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?tab=ai.turns&step=agent")
    assert has_element?(view, "[data-testid=run-turns-left-out]", "its model was not asked")
    refute has_element?(view, "[data-testid=run-turns-none]")

    :ok = Ash.destroy!(rule, opts(ctx))
    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?tab=ai.turns&step=done")
    refute has_element?(view, "[data-testid=run-turns-left-out]")
  end

  test "a turn's text starts at its left edge, live and once it is kept", ctx do
    AI.expect_call(ctx.stand_in, {:text, "Nothing to do."})
    run = run!(ctx)

    for user <- [ctx.admin, create_user_with_permissions!(["admin:dashboard:*"])] do
      {:ok, view, _html} =
        build_conn_for_host()
        |> log_in(user)
        |> live(@root <> run.id <> "?tab=ai.turns&step=agent")

      assert view |> element("[data-testid=run-turn-text]") |> render() =~ ">Nothing to do.</p>"
    end

    live =
      render_component(&Turns.render/1,
        record: %{step: %{type: "ai.agent"}},
        turns: [],
        left_out: nil,
        live: %{turn: 2, text: "Still\n  writing"}
      )

    assert live =~ ">Still\n  writing</p>"
  end

  test "a step that is not an agent says its turns show on an agent step", ctx do
    AI.expect_call(ctx.stand_in, {:text, "Nothing to do."})
    run = run!(ctx)

    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?tab=ai.turns&step=done")
    assert has_element?(view, "[data-testid=run-turns-not-agent]")
  end

  defp count_turns(html),
    do: html |> String.split(~s(data-testid="run-turn")) |> length() |> Kernel.-(1)
end
