# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.OpenApiChangedTest do
  @moduledoc """
  The OpenAPI file of a service on the hub changes (ADR 0083). A waiting card says an
  operation's words of now, and a yes to the ones it showed before runs nothing. One let run alone
  asks first once the file sends it to another address. A live workflow whose operation left the file
  waits and goes on when it is back. The eval suite of a workflow whose agent may call one is asked.
  """
  # The site's tool policies and the job queue are every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Factory}

  require Ash.Query

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.{EvalSuite, HubCall, HubServer, Run, Scope, Tools, Wait, WaitReason}
  alias MishkaAutomation.Hub.Call
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{AI, HubLua, OutsideApi, UrlToDraft}
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaCmsCore.Install.Extensions

  @moduletag :capture_log
  @tool "outside:shop:createorder"

  setup :automation_site

  setup ctx do
    Req.Test.set_req_test_to_shared(ctx)
    without_shipped!()
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    api = OutsideApi.start!()

    server =
      HubServer
      |> Ash.Changeset.for_create(:add, OutsideApi.attrs(api), opts(ctx))
      |> Ash.create!()

    drain()
    %{api: api, server: server}
  end

  defp policy!(ctx, policy),
    do:
      {:ok, _set} =
        StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@tool, ctx.site.id), policy)

  # The file says `paths` from now on, and a person refreshes the server's tools.
  defp file!(ctx, paths) do
    OutsideApi.set!(ctx.api, :description, OutsideApi.description(paths))

    HubServer
    |> Ash.get!(ctx.server.id, opts(ctx))
    |> Ash.Changeset.for_update(:refresh, %{}, opts(ctx))
    |> Ash.update!()
  end

  defp shop, do: OutsideApi.description()["paths"]
  defp without_orders, do: update_in(shop(), ["/orders"], &Map.delete(&1, "post"))

  defp orders do
    receive do
      {:outside_api, %{method: "POST"} = request} -> [JSON.decode!(request.body) | orders()]
      {:outside_api, _other} -> orders()
    after
      0 -> []
    end
  end

  defp workflow!(ctx, step) do
    draft = %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [Map.merge(%{"id" => "work", "group" => "main", "name" => "Order it"}, step)]
    }

    project = create_project!(actor: ctx.admin, tenant: ctx.site.id)

    published_workflow!(
      [name: "Orders", project_id: project.id, draft: draft],
      actor: ctx.admin,
      tenant: ctx.site.id
    )
  end

  defp yes(card, ctx),
    do: Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

  defp card!(ctx, id), do: Ash.get!(Wait, id, opts(ctx))

  test "a waiting card says an operation's words of now, and a yes to the old ones runs nothing",
       ctx do
    policy!(ctx, :ask)
    agent = HubLua.caller(ctx.admin, ctx.site.id, read_only: false)

    assert {:asked, %{call: call, card: id}} = Call.run(agent, @tool, %{"sku" => "a-1"})
    old = card!(ctx, id)
    assert unmarked(old.decision["subject"]) =~ "POST /orders. Creates an order"

    file!(ctx, put_in(shop(), ["/orders", "post", "summary"], "Orders and pays at once"))
    now = card!(ctx, id)
    assert unmarked(now.decision["subject"]) =~ "Orders and pays at once"
    assert now.decision["body"] =~ "The tool changed after this was asked"

    assert {:error, error} = yes(old, ctx)
    assert Exception.message(error) =~ "The tool changed after this was asked"
    assert {:asked, _waits} = Call.status(agent, call)
    assert orders() == []

    assert {:ok, _answered} = yes(now, ctx)
    assert {:ok, %{"answer" => %{"error" => false}}} = Call.status(agent, call)
    assert orders() == [%{"sku" => "a-1"}]
  end

  test "an operation that changes after the yes runs nothing, and one that left cannot have a yes",
       ctx do
    policy!(ctx, :ask)
    agent = HubLua.caller(ctx.admin, ctx.site.id, read_only: false)
    ask = fn sku -> Call.run(agent, @tool, %{"sku" => sku}) end

    assert {:asked, %{call: call, card: id}} = ask.("a-1")
    assert {:ok, _answered} = ctx |> card!(id) |> yes(ctx)
    file!(ctx, put_in(shop(), ["/orders", "post", "summary"], "Orders and pays at once"))
    assert {:refused, {:changed, _sentence}} = Call.status(agent, call)

    assert {:asked, %{card: id}} = ask.("a-2")
    file!(ctx, without_orders())
    assert {:error, error} = ctx |> card!(id) |> yes(ctx)
    assert Exception.message(error) =~ "does not offer this tool any more"
    assert orders() == []
  end

  test "the card of a workflow's step names the operation and says what it does", ctx do
    policy!(ctx, :ask)
    settings = %{"tool" => @tool, "args" => %{"sku" => "b-1"}}
    workflow = workflow!(ctx, %{"type" => "cms.tool_call", "settings" => settings})
    at_level!(workflow, 4)
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()

    assert [%{decision: decision}] =
             Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(opts(ctx))

    assert unmarked(decision["title"]) =~ ~s("Createorder: shop")

    assert unmarked(decision["body"]) =~
             "In the words of the outside server Shop: POST /orders. Creates an order"

    assert orders() == []
  end

  defp step_card!(ctx, args \\ %{"sku" => "b-1"}) do
    workflow =
      workflow!(ctx, %{
        "type" => "cms.tool_call",
        "settings" => %{"tool" => @tool, "args" => args}
      })

    at_level!(workflow, 4)
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    {run, Wait |> Ash.Query.filter(run_id == ^run.id and state == :open) |> Ash.read!(opts(ctx))}
  end

  test "the card of a workflow's step says the words of now too, and a yes to it runs them",
       ctx do
    policy!(ctx, :ask)
    {run, [old]} = step_card!(ctx)

    file!(ctx, put_in(shop(), ["/orders", "post", "summary"], "Orders and pays at once"))
    now = card!(ctx, old.id)
    body = unmarked(now.decision["body"])
    assert body =~ "The tool changed after this was asked"
    assert body =~ "POST /orders. Orders and pays at once"
    refute body =~ "Creates an order"
    assert body =~ "Sku: b-1"

    assert {:error, error} = yes(old, ctx)
    assert Exception.message(error) =~ "The tool changed after this was asked"
    assert %{state: :open} = card!(ctx, old.id)

    # Changed once more, it says so once.
    file!(ctx, put_in(shop(), ["/orders", "post", "summary"], "Orders for free"))
    again = card!(ctx, old.id)
    assert again.decision["body"] |> String.split("The tool changed") |> length() == 2
    assert unmarked(again.decision["body"]) =~ "POST /orders. Orders for free"

    assert {:ok, answered} = yes(again, ctx)
    assert unmarked(Card.answered_text(answered, :approved)) == "Approved. The run goes on."
    drain()
    assert %{state: :succeeded} = Ash.get!(Run, run.id, opts(ctx))
    assert orders() == [%{"sku" => "b-1"}]
  end

  test "an agent's review card says the words of now, and a yes to it runs the call", ctx do
    policy!(ctx, :ask)
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    AI.expect_call(stand_in, {:tool_calls, [{"outside-shop-createorder", %{"sku" => "c-1"}}]})
    AI.expect_call(stand_in, {:text, "Ordered."})

    workflow =
      workflow!(ctx, %{
        "type" => "ai.agent",
        "settings" => %{"prompt" => "Order c-1.", "tools" => [@tool], "max_tokens" => 128}
      })

    at_level!(workflow, 4)
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()

    [old] =
      Wait |> Ash.Query.filter(run_id == ^run.id and state == :open) |> Ash.read!(opts(ctx))

    assert unmarked(inspect(old.decision)) =~ "POST /orders. Creates an order"

    file!(ctx, put_in(shop(), ["/orders", "post", "summary"], "Orders and pays at once"))
    now = card!(ctx, old.id)
    said = unmarked(inspect(now.decision))
    assert said =~ "The tool changed after this was asked"
    assert said =~ "POST /orders. Orders and pays at once"
    refute said =~ "Creates an order"

    assert {:error, error} = yes(old, ctx)
    assert Exception.message(error) =~ "The tool changed after this was asked"
    assert orders() == []

    assert {:ok, _answered} = yes(now, ctx)
    drain()
    assert %{state: :succeeded} = Ash.get!(Run, run.id, opts(ctx))
    assert orders() == [%{"sku" => "c-1"}]
  end

  test "a yes to a step whose operation left the file says that the run waits for it", ctx do
    policy!(ctx, :ask)
    {run, [card]} = step_card!(ctx)
    file!(ctx, without_orders())

    assert {:ok, answered} = ctx |> card!(card.id) |> yes(ctx)
    said = unmarked(Card.answered_text(answered, :approved))
    assert said =~ "Approved. The run waits for its tool"
    assert said =~ "does not offer"
    refute said =~ "goes on"

    drain()

    assert %{state: :waiting, waits_for_need: true} =
             Ash.get!(Run, run.id, [load: [:waits_for_need]] ++ opts(ctx))

    assert orders() == []
  end

  test "a step that hands an operation what it does not take fails with why, and asks nobody",
       ctx do
    policy!(ctx, :ask)
    {run, cards} = step_card!(ctx, %{"sku" => "{{input.none}}", "count" => "two"})
    assert cards == []

    assert %{state: :failed, error: error} = Ash.get!(Run, run.id, opts(ctx))
    assert unmarked(inspect(error)) =~ "sku is required"
    assert unmarked(inspect(error)) =~ "count must be a whole number"
    assert orders() == []
  end

  test "an operation let run alone asks first once the file sends it elsewhere, until chosen again",
       ctx do
    policy!(ctx, :alone)
    agent = HubLua.caller(ctx.admin, ctx.site.id, read_only: false)
    order = fn -> Call.run(agent, @tool, %{"sku" => "a-1"}) end
    assert {:ok, _answer} = order.()

    file!(ctx, Map.put(without_orders(), "/orders/paid", Map.take(shop()["/orders"], ["post"])))
    assert {:asked, _card} = order.()
    assert [_the_first] = orders()

    policy!(ctx, :alone)
    assert {:ok, _answer} = order.()
  end

  test "a live workflow waits while its operation is not in the file, and goes on when it is",
       ctx do
    policy!(ctx, :alone)
    settings = %{"tool" => @tool, "args" => %{"sku" => "b-2"}}
    workflow = workflow!(ctx, %{"type" => "cms.tool_call", "settings" => settings})

    at_level!(workflow, 4)

    file!(ctx, without_orders())
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()

    assert %{state: :held, held_for: :needs, needs: ["tool:" <> @tool]} =
             Ash.get!(Run, run.id, opts(ctx))

    assert orders() == []

    assert %{@tool => :unlisted} = held = WaitReason.Tool.missing([@tool], ctx.site.id)
    assert WaitReason.Tool.short(@tool, held[@tool]) =~ "does not offer"

    file!(ctx, shop())
    drain()
    assert %{state: :succeeded} = Ash.get!(Run, run.id, opts(ctx))
    assert orders() == [%{"sku" => "b-2"}]

    master = create_user_with_permissions!(["*"])

    for {action, opts} <- [hub_log: opts(ctx), master_hub_log: [actor: master]] do
      calls = HubCall |> Ash.Query.for_read(action, %{tool: @tool}, opts)
      assert [%{} = call | _older] = Ash.read!(calls)
      assert unmarked(Cells.client_name(call)) == ~s(Workflow "Orders")
    end
  end

  test "the suite of a workflow whose agent may call one is asked, once the file changed", ctx do
    ctx = Map.merge(ctx, UrlToDraft.models!(ctx.site, ctx.admin))
    settings = %{"job" => "default", "prompt" => "Order it.", "tools" => [@tool]}

    suite =
      ctx
      |> workflow!(%{"type" => "ai.agent", "settings" => settings})
      |> workflow_suite!(ctx.admin)

    example!(suite, "One", input: %{"start" => %{}}, expect: ["rule.accepts"])
    asked = fn -> Ash.get!(EvalSuite, suite.id, opts(ctx)).asked_why end

    file!(ctx, shop())
    assert asked.() == nil

    file!(ctx, put_in(shop(), ["/orders", "post", "summary"], "Orders and pays at once"))
    assert asked.() == "tool"
  end
end
