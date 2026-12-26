# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubCallKeyTest do
  @moduledoc """
  An outside agent's call with a key, over the hub's address (#64, ADR 0044): the same call sent
  again does its work once and is answered what the first one did, whichever way it is sent
  (`call_tool`, a listed tool's `_meta`, a script's `hub.call`), and also when a person decides
  first; two agents that use the same key never meet.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.{HubCall, HubClaim, Project, Scope, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @create "hub_test:project:create"

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    master = create_user_with_permissions!(["*"])

    hub_mcp!(key: "one", tools: [@create], reads_only: false, actor: admin, tenant: site.id)

    %{
      admin: admin,
      master: master,
      agent: key!(admin, site, admin),
      other_agent: key!(admin, site, admin),
      master_agent: key!(master, site, master)
    }
  end

  defp key!(user, site, actor) do
    [group: "one", read_only: false, user_id: user.id, actor: actor, tenant: site.id]
    |> hub_key!()
    |> then(& &1.__metadata__.token)
  end

  defp sent(token, name, params) do
    {200, %{"content" => [%{"text" => text} | _rest]}} =
      build_conn_for_host()
      |> call_hub(token, "one", "tools/call", Map.put(params, "name", name))
      |> hub_answer()

    JSON.decode!(text)
  end

  defp fixed(token, name, input),
    do: sent(token, name, %{"arguments" => %{"input" => input}})

  defp make(token, name, key),
    do:
      fixed(token, "call_tool", %{
        "name" => @create,
        "arguments" => %{"input" => %{"name" => name}},
        "key" => key
      })

  defp names(site) do
    Project
    |> Ash.read!(tenant: site.id, authorize?: false)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  defp code(%{"errors" => [%{"code" => code} | _more]}), do: code

  defp asks_first(ctx) do
    {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :ask)
    :ok
  end

  defp decide(ctx, card_id, answer) do
    {:ok, _answered} =
      Wait
      |> Ash.get!(card_id, authorize?: false, tenant: ctx.site.id)
      |> Scope.update(
        :answer,
        %{answer: %{"answer" => answer, "note" => "As planned"}},
        ctx.admin
      )
  end

  test "the same call twice does its work once, a site admin's agent and a master's", ctx do
    for {token, name} <- [{ctx.agent, "Admin"}, {ctx.master_agent, "Master"}] do
      assert %{"status" => "ok", "result" => %{"id" => id}} = make(token, name, "k-1")
      assert %{"status" => "ok", "result" => %{"id" => ^id}} = make(token, name, "k-1")
    end

    assert names(ctx.site) == ["Admin", "Master"]
  end

  test "with no key each call is its own; the key of one agent is not another's", ctx do
    # A call that runs again asks for a name that is taken now; one that did not would answer the first's result.
    taken = &assert(%{"errors" => [%{"fields" => ["name"]}]} = &1)
    assert %{"status" => "ok"} = make(ctx.agent, "Same", nil)
    taken.(make(ctx.agent, "Same", nil))
    assert %{"status" => "ok"} = make(ctx.agent, "Keyed", "k-1")
    taken.(make(ctx.other_agent, "Keyed", "k-1"))
    assert names(ctx.site) == ["Keyed", "Same"]
  end

  test "a key used for another call is refused, and so is one the hub does not take", ctx do
    assert %{"status" => "ok"} = make(ctx.agent, "First", "k-1")
    assert "key_reused" == ctx.agent |> make("Second", "k-1") |> code()
    for bad <- ["", String.duplicate("k", 201), 7], do: assert(code(make(ctx.agent, "Bad", bad)))
    assert names(ctx.site) == ["First"]
  end

  test "a tool listed by its own name takes the key in _meta", ctx do
    call = fn ->
      sent(ctx.agent, "hub_test__project__create", %{
        "arguments" => %{"input" => %{"name" => "Listed"}},
        "_meta" => %{"mishka.tools/key" => "k-1"}
      })
    end

    assert %{"status" => "ok", "result" => %{"id" => id}} = call.()
    assert %{"status" => "ok", "result" => %{"id" => ^id}} = call.()
    assert names(ctx.site) == ["Listed"]
  end

  test "a script sent again makes a call with a key once", ctx do
    script = ~s"""
    local made = assert(hub.call("#{@create}", {input = {name = "Script"}}, "k-1"))
    return made.id
    """

    assert %{"status" => "ok", "result" => id} =
             fixed(ctx.agent, "lua_eval", %{"script" => script})

    assert %{"status" => "ok", "result" => ^id} =
             fixed(ctx.agent, "lua_eval", %{"script" => script})

    assert names(ctx.site) == ["Script"]

    wrong = ~s|return hub.call("#{@create}", {input = {name = "Wrong"}}, {})|
    assert %{"errors" => [_one]} = fixed(ctx.agent, "lua_eval", %{"script" => wrong})
    assert names(ctx.site) == ["Script"]
  end

  describe "a tool that asks first" do
    setup :asks_first

    test "asks once; after the yes the same call runs it, and again answers its result", ctx do
      assert %{"status" => "asked", "call" => call, "card" => card} =
               make(ctx.agent, "Asked", "k-1")

      assert %{"status" => "asked", "call" => ^call} = make(ctx.agent, "Asked", "k-1")
      decide(ctx, card, "approved")

      assert %{"status" => "ok", "result" => %{"id" => id}} = make(ctx.agent, "Asked", "k-1")
      assert %{"status" => "ok", "result" => %{"id" => ^id}} = make(ctx.agent, "Asked", "k-1")
      assert %{"status" => "done"} = fixed(ctx.agent, "decision_status", %{"call" => call})
      assert names(ctx.site) == ["Asked"]
      assert [_one] = Ash.read!(Wait, authorize?: false, tenant: ctx.site.id)
    end

    test "run by decision_status, the same call sent again answers what it did", ctx do
      assert %{"call" => call, "card" => card} = make(ctx.agent, "Looked", "k-1")
      decide(ctx, card, "approved")

      assert %{"status" => "ok", "result" => %{"id" => id}} =
               fixed(ctx.agent, "decision_status", %{"call" => call})

      assert %{"status" => "ok", "result" => %{"id" => ^id}} = make(ctx.agent, "Looked", "k-1")
      assert names(ctx.site) == ["Looked"]
    end

    test "after a no the same call stays refused and asks nobody again", ctx do
      assert %{"call" => call, "card" => card} = make(ctx.agent, "No", "k-1")
      decide(ctx, card, "rejected")

      for _again <- 1..2 do
        assert "rejected" == ctx.agent |> make("No", "k-1") |> code()

        assert %{"errors" => [%{"code" => "rejected", "message" => said}]} =
                 fixed(ctx.agent, "decision_status", %{"call" => call})

        assert said =~ "As planned"
      end

      assert names(ctx.site) == []
      assert [_one] = Ash.read!(Wait, authorize?: false, tenant: ctx.site.id)
    end

    test "approved but refused before it ran, its key is free", ctx do
      assert %{"call" => call, "card" => card} = make(ctx.agent, "Never", "k-1")
      decide(ctx, card, "approved")
      {:ok, _never} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :never)

      assert "never" == ctx.agent |> fixed("decision_status", %{"call" => call}) |> code()
      assert [] = Ash.read!(HubClaim, authorize?: false, tenant: ctx.site.id)

      assert %HubCall{outcome: :refused} =
               Ash.get!(HubCall, call, authorize?: false, tenant: ctx.site.id)

      assert names(ctx.site) == []
    end

    test "stopped as the approved call ran, the same call says it may have run", ctx do
      assert %{"card" => card} = make(ctx.agent, "Stopped", "k-1")
      decide(ctx, card, "approved")
      assert %{"status" => "ok"} = make(ctx.agent, "Stopped", "k-1")
      [claim] = Ash.read!(HubClaim, authorize?: false, tenant: ctx.site.id)
      # What a server that stopped in the middle of the call leaves.
      Ash.Seed.update!(claim, %{state: :started, outcome: nil, result: nil})

      assert "uncertain" == ctx.agent |> make("Stopped", "k-1") |> code()
      assert names(ctx.site) == ["Stopped"]
    end
  end
end
