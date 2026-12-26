# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.NeverAllowedTest do
  @moduledoc """
  "Never allowed, at any level" (`MishkaAutomation.BlockRule`) at the hub's one door (#300): a call
  that comes from a run is refused when a rule of the site names its tool, whichever way the run
  came to the door, whoever it acts for, and whatever a card said. An agent outside a run is no
  workflow, so the hub's own rules are for it.

  The agent step's own scenarios are in `test/scenarios/ai_agent_workflow_test.exs`.
  """
  # The hub's test tools are plugins on a global event, and the kept rules are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua

  alias MishkaAutomation.{BlockRule, HubCall, HubClaim, Project}
  alias MishkaAutomation.Hub.{Call, Catalog, Rules}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation

  require Ash.Query

  @create "hub_test:project:create"
  @read "hub_test:project:read"
  @why "A person does this."

  setup :automation_site

  setup ctx do
    :ok = plug_in(Operation.event(), HubOperations)

    :ok =
      MishkaCmsCore.Install.Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    allow!(ctx, @create)
    :ok
  end

  defp allow!(ctx, name),
    do:
      {:ok, _} =
        StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name, ctx.site.id), :alone)

  defp block!(ctx, pattern),
    do: MishkaAutomation.block_step(pattern, @why, opts(ctx)) |> elem(1)

  defp origin, do: %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}

  defp of_run(ctx, user \\ nil),
    do: caller(user || ctx.admin, ctx.site.id, read_only: false, origin: origin())

  defp outside(ctx), do: caller(ctx.admin, ctx.site.id, read_only: false)
  defp launch, do: %{"input" => %{"name" => "Launch"}}

  defp projects(ctx) do
    Project
    |> Ash.Query.filter(name == "Launch")
    |> Ash.count!(tenant: ctx.site.id, authorize?: false)
  end

  defp rows(ctx) do
    HubCall
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  describe "a call of a run" do
    test "is refused with the rule and its why, and its row says so; one from outside runs",
         ctx do
      block!(ctx, @create)

      assert {:refused, {:blocked, sentence}} = Call.run(of_run(ctx), @create, launch())
      assert sentence =~ @create
      assert sentence =~ @why
      assert projects(ctx) == 0

      assert [%{outcome: :refused, reason: "rule:blocked"} = row] = rows(ctx)
      assert HubCall.refusal(row) == sentence

      refute @create in names(of_run(ctx))
      assert @create in names(outside(ctx))
      assert {:ok, _made} = Call.run(outside(ctx), @create, launch())
    end

    defp names(caller), do: caller |> Catalog.for("all") |> Enum.map(& &1.name)

    test "is refused once a person approved it, and under a key it writes no claim", ctx do
      block!(ctx, "hub_test:*:create")

      assert {:refused, {:blocked, _sentence}} =
               Call.run(of_run(ctx), @create, launch(), asked: true, key: "run:agent:1:1:call")

      assert projects(ctx) == 0
      assert Ash.count!(HubClaim, tenant: ctx.site.id, authorize?: false) == 0
    end

    test "is refused for a master too, and a rule of another site holds nothing here", ctx do
      master = create_user_with_permissions!(["*"], [])
      other = automation_site(%{})
      {:ok, _rule} = MishkaAutomation.block_step(@create, @why, opts(other))
      assert {:ok, _made} = Call.run(of_run(ctx, master), @create, launch())

      block!(ctx, @create)
      assert {:refused, {:blocked, _sentence}} = Call.run(of_run(ctx, master), @create, launch())
      assert projects(ctx) == 1
    end

    test "is refused from the call after the rule on, and let run from the call after it was lifted",
         ctx do
      caller = of_run(ctx)
      assert {:ok, _made} = Call.run(caller, @create, launch())

      rule = block!(ctx, @create)
      assert {:refused, {:blocked, _sentence}} = Call.run(caller, @create, launch())
      assert {:refused, {:blocked, _sentence}} = Call.verdict(caller, @create, launch())

      :ok = Ash.destroy!(rule, opts(ctx))

      again = put_in(launch(), ["input", "name"], "Again")
      assert {:ok, %{"name" => "Again"}} = Call.run(caller, @create, again)
    end

    test "asks no query for the rules once they are kept, whatever their number", ctx do
      caller = of_run(ctx)
      {_first, _warm} = queries(fn -> Call.run(caller, @read, %{}) end)
      {{:ok, _records}, without} = queries(fn -> Call.run(caller, @read, %{}) end)

      for n <- 1..5, do: block!(ctx, "deploy#{n}.*")
      {{:ok, _records}, first} = queries(fn -> Call.run(caller, @read, %{}) end)
      {{:ok, _records}, next} = queries(fn -> Call.run(caller, @read, %{}) end)

      assert first -- without == ["mishka_automation_block_rules"]
      assert next == without
    end

    test "a script's calls are refused as any other, through code mode too", ctx do
      block!(ctx, @create)
      script = ~s|return hub.call("#{@create}", {input = {name = "Launch"}})|

      ctx |> of_run() |> lua_eval(script) |> assert_refused(@create, "blocked")
      assert projects(ctx) == 0

      ctx |> outside() |> lua_eval(script) |> assert_ran(@create)
      assert projects(ctx) == 1
    end

    test "of a tool of an outside server never reaches it", ctx do
      server =
        OutsideServer.start!(
          tools: [OutsideServer.tool("Close Issue")],
          answer: fn "Close Issue", _args, _headers -> {:ok, "closed"} end
        )

      MishkaAutomation.HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Issues", url: server.url, auth: "none", prefix: "issues"},
        opts(ctx)
      )
      |> Ash.create!()

      drain()
      allow!(ctx, "outside:issues:close_issue")
      block!(ctx, "outside:*")

      assert {:refused, {:blocked, _sentence}} =
               Call.run(of_run(ctx), "outside:issues:close_issue", %{"number" => 3}, asked: true)

      refute_received {:outside_server, _port, %{method: "tools/call"}}
    end
  end

  describe "rules that cannot be read" do
    test "are an error, never an empty list" do
      assert {:error, _why} = Kept.never("not-a-site")
    end

    test "refuse every tool to a run, with a sentence that says so", ctx do
      set = %{Rules.of(ctx.site.id, of_run(ctx)) | never: {:error, :down}}
      tool = Tools.of(@read)

      assert %{cap: :never, source: :blocked} = rule = Rules.verdict(set, tool, of_run(ctx))
      assert {:blocked, sentence} = Call.never(of_run(ctx), tool, rule)
      assert sentence =~ "could not be read"
      assert %{cap: :alone} = Rules.verdict(set, tool, outside(ctx))
    end

    test "a set built with no asker reads them for a run", ctx do
      block!(ctx, @create)
      set = Rules.of(ctx.site.id)

      assert %{source: :blocked} = Rules.verdict(set, Tools.of(@create), {:workflow, ctx.admin})
    end
  end

  test "a rule lifts only by a person, so no run opens its own way", ctx do
    rule = block!(ctx, @create)

    assert {:refused, {:person, _line}} =
             Call.run(of_run(ctx), "automation:block_rule:destroy", %{"id" => rule.id},
               asked: true
             )

    assert [%{id: id}] = Ash.read!(BlockRule, opts(ctx))
    assert id == rule.id
  end
end
