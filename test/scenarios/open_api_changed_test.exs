# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.OpenApiChangedTest do
  @moduledoc """
  The OpenAPI file of a service on the hub changes (ADR 0083). A yes to a card that showed
  an operation as the file said it before runs nothing, and the caller asks again. One let run alone
  asks first once the file sends it to another address. A live workflow whose operation left the file
  waits and goes on when it is back. The eval suite of a workflow whose agent may call one is asked.
  """
  # The site's tool policies and the job queue are every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Factory}

  alias MishkaAutomation.{EvalSuite, HubServer, Run, Scope, Tools, Wait}
  alias MishkaAutomation.Hub.Call
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{HubLua, OutsideApi, UrlToDraft}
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

  test "a yes to the old words of an operation runs nothing; the next card has the new ones",
       ctx do
    policy!(ctx, :ask)
    agent = HubLua.caller(ctx.admin, ctx.site.id, read_only: false)
    order = fn -> Call.run(agent, @tool, %{"sku" => "a-1"}) end

    yes = fn card ->
      {:ok, _answered} =
        Wait
        |> Ash.get!(card, opts(ctx))
        |> Scope.update(:answer, %{answer: %{"answer" => "approved"}}, ctx.admin)
    end

    assert {:asked, %{call: old, card: card}} = order.()
    file!(ctx, Map.put(without_orders(), "/orders/paid", Map.take(shop()["/orders"], ["post"])))
    yes.(card)
    assert {:refused, {:changed, _sentence}} = Call.status(agent, old)
    assert orders() == []

    assert {:asked, %{call: call, card: card}} = order.()
    assert unmarked(Ash.get!(Wait, card, opts(ctx)).decision["subject"]) =~ "POST /orders/paid"
    yes.(card)
    assert {:ok, %{"answer" => %{"error" => false}}} = Call.status(agent, call)
    assert orders() == [%{"sku" => "a-1"}]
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

    file!(ctx, shop())
    drain()
    assert %{state: :succeeded} = Ash.get!(Run, run.id, opts(ctx))
    assert orders() == [%{"sku" => "b-2"}]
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
