# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.OnePageTest do
  @moduledoc """
  The extension of `docs/plugin-in-one-page.md` (#356), with nothing of Automation changed for it:
  its action is a step of a workflow its template made, a tool of an agent and a tool of the MCP
  hub, each with the caller's own permissions; its question to a model answers a value of its
  shape, counts in the site's spend and is refused by the budget; and the one module that calls
  Automation compiles without it and then hides the feature.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  import ExUnit.CaptureIO, only: [with_io: 2]
  import MishkaAutomation.Test.Spend
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.Run
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Install.Extensions
  alias OutsideShop.{Product, Tagging}

  @restock "shop:product:restock"
  @asked [:mishka_cms, :automation_ai, :asked]

  setup do
    :ok = plug_in("agent:actions", Product.Actions)
    :ok = plug_in(:templates, OutsideShop.Templates.Hook)
    :ok
  end

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    people = ["admin:dashboard:automation:*", "admin:dashboard:shop:product"]
    keeper = create_user_with_permissions!(people, site_id: ctx.site.id)

    hat =
      Product
      |> Ash.Changeset.for_create(:create, %{name: "Wool hat"},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

    %{keeper: keeper, hat: hat, own: [actor: keeper, tenant: ctx.site.id]}
  end

  defp stock(hat),
    do: Ash.get!(Product, hat.id, tenant: hat.site_id, authorize?: false).stock

  defp published!(ctx, draft) do
    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(ctx.own)
    |> at_level!(4)
  end

  defp run!(ctx, workflow, input) do
    run = start_run!(%{workflow_id: workflow.id, input: input}, ctx.own)
    drain()
    run
  end

  defp say_yes!(ctx) do
    [card] = for %{state: :open} = card <- MishkaAutomation.list_waits!(ctx.own), do: card
    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, ctx.own)
    drain()
  end

  defp state(ctx, run), do: Ash.get!(Run, run.id, ctx.own).state

  describe "the action" do
    test "is a step of the workflow the template makes, run after a person's yes", ctx do
      {:ok, answers} =
        OutsideShop.Templates.Restock.Asks.builder(%{approver: "user:" <> ctx.keeper.id, by: 5})

      workflow = published!(ctx, OutsideShop.Templates.Restock.draft(answers))
      run = run!(ctx, workflow, %{"product" => ctx.hat.id})

      assert state(ctx, run) == :waiting
      assert stock(ctx.hat) == 0

      say_yes!(ctx)

      assert state(ctx, run) == :succeeded
      assert stock(ctx.hat) == 5
    end

    test "is a tool of the hub for who may restock, asked first, and for nobody else", ctx do
      args = %{"id" => ctx.hat.id, "input" => %{"by" => 3}}

      clerk =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      clerk = caller(clerk, ctx.site.id, read_only: false)
      keeper = caller(ctx.keeper, ctx.site.id, read_only: false)

      clerk |> call_tool(@restock, args) |> assert_denied()
      answer = keeper |> call_tool("shop:product:read") |> assert_allowed()
      assert ctx.hat.id in record_ids(answer)

      # A change asks a person first, until the site sets it otherwise.
      assert {:asked, %{status: "waiting"}} = call_tool(keeper, @restock, args)
      assert stock(ctx.hat) == 0
    end

    test "is a tool an agent of a workflow calls", ctx do
      stand_in = AI.stand_in!()
      AI.provider!(stand_in, ctx.own)

      call = {"shop-product-restock", %{"id" => ctx.hat.id, "input" => %{"by" => 2}}}
      AI.expect_call(stand_in, {:tool_calls, [call]})

      workflow =
        published!(ctx, %{
          "meta" => %{"name" => "Shop keeper"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => [
            %{
              "id" => "agent",
              "group" => "main",
              "type" => "ai.agent",
              "name" => "Agent",
              "settings" => %{
                "prompt" => "Restock hats.",
                "tools" => [@restock],
                "max_tokens" => 64
              }
            }
          ]
        })

      run = run!(ctx, workflow, %{})
      assert stock(ctx.hat) == 0

      AI.expect_call(stand_in, {:text, "Two more hats."})
      say_yes!(ctx)

      assert state(ctx, run) == :succeeded
      assert stock(ctx.hat) == 2
    end
  end

  describe "the question to a model" do
    setup ctx do
      :ok = plug_in("automation:step_types", OutsideShop.Tags.Hook)
      stand_in = AI.stand_in!()
      AI.provider!(stand_in, ctx.own ++ (ctx[:provider] || []))
      watch_telemetry([@asked])
      %{stand_in: stand_in}
    end

    defp tag!(ctx) do
      task = Task.async(fn -> Tagging.tag(ctx.site.id, ctx.keeper, ctx.hat) end)
      assert_receive {@asked, _ref, _count, _meta}
      drain()
      Task.await(task)
    end

    test "answers a value of the shop's shape and counts in the site's spend", ctx do
      tags = %{"kind" => "hat", "season" => "winter", "gift" => true}
      follow_spend(ctx.site)
      AI.expect_call(ctx.stand_in, {:object, tags})

      assert {:ok, %{answer: ^tags}} = tag!(ctx)

      assert %{tokens_in: 12, started_by_id: by} = assert_spend(ctx.site)
      assert by == ctx.keeper.id
      assert render_component(&Tagging.button/1, site_id: ctx.site.id) =~ "Suggest tags"
    end

    @tag provider: [prices: %{"stand-in-small" => {"0", "10000"}}]
    @tag :capture_log
    test "is refused with a sentence when the budget is reached", ctx do
      budget!(ctx.site, cap: 20)
      usage!(ctx.site, cost: "15.00")

      assert {:error, sentence} = tag!(ctx)
      assert unmarked(sentence) =~ "Held"
      refute_received {:ai_stand_in, _port, _seen}
    end
  end

  test "the module that calls Automation compiles without it, and hides the feature", ctx do
    code =
      "test/support/outside_shop/tagging.ex"
      |> File.read!()
      |> String.replace("defmodule OutsideShop.Tagging do", "defmodule OutsideShop.Alone do")
      |> String.replace("MishkaAutomation.API", "OutsideShop.NoAutomation")

    {[{alone, _binary}], said} = with_io(:stderr, fn -> Code.compile_string(code) end)

    on_exit(fn ->
      :code.purge(alone)
      :code.delete(alone)
    end)

    assert said == ""
    refute alone.available?(ctx.site.id)
    assert {:error, :not_available} = alone.tag(ctx.site.id, ctx.keeper, ctx.hat)
    assert render_component(&alone.button/1, site_id: ctx.site.id) == ""
  end

  test "the block reads nothing from the database" do
    assert {html, []} =
             queries(fn ->
               render_component(&OutsideShop.Blocks.stock/1, context: %{site_id: nil})
             end)

    assert html =~ "2 products are sold out"
  end
end

defmodule OutsideShop.Templates.RestockContractTest do
  use MishkaAutomation.Test.PluginCase,
    kind: :templates,
    module: OutsideShop.Templates.Restock,
    async: true
end
