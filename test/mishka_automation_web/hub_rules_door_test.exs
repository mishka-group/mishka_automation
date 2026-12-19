# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRulesDoorTest do
  @moduledoc """
  One answer everywhere (#193, stage 2): with a plugin's rules and the site's Never, the
  catalogue, `tools/list` of a made MCP in full mode, `find_tools`, `describe_tool` and a real
  `call_tool` agree: a tool is callable exactly when it is listed. A tool kept for a person
  answers its line, a check may add Ask first but never take it away, a rule that decides is
  told on telemetry and named in the call log, and reading the rules makes no query.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the rules are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Rules}
  alias MishkaAutomation.HubCall
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubAskCheck, HubOperations, HubRules, HubTools}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @keys "admin:dashboard:automation:hub:keys"
  @manage "admin:dashboard:automation:hub:manage"
  @area "admin:dashboard:automation:project"
  @workflow "admin:dashboard:automation:workflow"
  @picked [
    "workflows.read",
    "hub_test:project:read",
    "hub_test:project:create",
    "hub_test:project:update"
  ]
  @door ~w(call_tool decision_status describe_tool find_tools lua_docs lua_eval)

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = plug_in("hub:rules", HubRules)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    admin =
      create_user_with_permissions!(
        [@manage, @keys, @area, @workflow, "admin:dashboard:automation:settings"],
        site_id: site.id
      )

    {:ok, _never} =
      StandIns.set_tool_policy(admin, site.id, Tools.of("workflows.read"), :never)

    hub_mcp!(key: "rules", tools: @picked, reads_only: false, actor: admin, tenant: site.id)
    key = hub_key!(group: "rules", read_only: false, actor: admin, tenant: site.id)

    {:ok, caller} =
      Caller.builder(%{user: admin, site_id: site.id, group: "rules", read_only: false})

    project =
      MishkaAutomation.Test.Factory.create_project!([name: "Asked about"],
        actor: admin,
        tenant: site.id
      )

    %{admin: admin, token: key.__metadata__.token, client: key, caller: caller, project: project}
  end

  defp wire(name), do: name |> String.replace(":", "__") |> String.replace(".", "-")

  defp hub(token, method, params \\ %{}),
    do: build_conn_for_host() |> call_hub(token, "rules", method, params) |> hub_answer()

  defp tool_call(token, name, arguments) do
    {200, %{"content" => [%{"text" => text} | _rest]}} =
      hub(token, "tools/call", %{"name" => name, "arguments" => %{"input" => arguments}})

    case Jason.decode(text) do
      {:ok, json} -> json
      {:error, _} -> flunk("not JSON from #{name}: #{text}")
    end
  end

  defp listed(token) do
    {200, %{"tools" => tools}} = hub(token, "tools/list")
    (tools |> Enum.map(& &1["name"])) -- @door
  end

  test "the catalogue, tools/list, find_tools, describe_tool and call_tool agree", ctx do
    offered = ctx.caller |> Catalog.for("rules") |> Enum.map(& &1.name) |> Enum.sort()

    assert offered == ["hub_test:project:read", "hub_test:project:update"]
    assert ctx.token |> listed() |> Enum.sort() == Enum.map(offered, &wire/1)

    found = tool_call(ctx.token, "find_tools", %{"text" => ""})
    assert found["tools"] |> Enum.map(& &1["name"]) |> Enum.sort() == offered

    for name <- @picked do
      described = tool_call(ctx.token, "describe_tool", %{"name" => name})
      called = tool_call(ctx.token, "call_tool", %{"name" => name, "arguments" => %{}})

      case name in offered do
        true ->
          assert described["status"] == "ok"

          assert Map.get(called, "status", called["class"]) in [
                   "ok",
                   "asked",
                   "invalid",
                   "unknown"
                 ]

        false ->
          refused = %{"workflows.read" => "never", "hub_test:project:create" => "not_found"}
          assert %{"errors" => [%{"code" => code}]} = described
          assert code == Map.fetch!(refused, name)
          assert called["class"] in ["not_found", "forbidden"]
      end
    end
  end

  test "a tool kept for a person answers its line; Never names whose rule says it", ctx do
    assert %{"errors" => [%{"code" => "person", "message" => message}]} =
             tool_call(ctx.token, "call_tool", %{"name" => "hub_test:project:create"})

    assert message =~ "Add a project"

    for fixed <- ["call_tool", "describe_tool"] do
      assert %{"class" => "forbidden", "errors" => [%{"code" => "never", "message" => never}]} =
               tool_call(ctx.token, fixed, %{"name" => "workflows.read"})

      assert never =~ "The Library choice says Never for workflows.read"
    end

    assert %{"tools" => tools, "message" => found} =
             tool_call(ctx.token, "find_tools", %{"text" => "workflows.read"})

    refute Enum.any?(tools, &(&1["name"] == "workflows.read"))

    assert found =~ "says Never for workflows.read"

    assert %{"errors" => [%{"code" => "not_found"}]} =
             tool_call(ctx.token, "describe_tool", %{"name" => "workflows.forged"})
  end

  test "a person's tool for a key that could not use it anyway is not_found", ctx do
    person = create_user_with_permissions!([@workflow], site_id: ctx.site.id)
    theirs = hub_key!(group: "rules", user_id: person.id, actor: ctx.admin, tenant: ctx.site.id)

    assert %{"errors" => [%{"code" => "not_found"}]} =
             tool_call(theirs.__metadata__.token, "call_tool", %{
               "name" => "hub_test:project:create"
             })
  end

  test "a rule that decides is told on telemetry and named by its source in the log", ctx do
    ref = watch_telemetry([Call.capped_event(), [:mishka_cms, :automation_hub, :call, :stop]])

    assert {:refused, {:person, _line}} =
             Call.run(ctx.caller, "hub_test:project:create", %{"input" => %{"name" => "x"}})

    assert_received {[:mishka_cms, :automation_hub, :rule, :capped], ^ref, %{count: 1},
                     %{tool: "hub_test:project:create", cap: :person, source: :plugin}}

    assert_received {[:mishka_cms, :automation_hub, :call, :stop], ^ref, _measures,
                     %{rule_source: :plugin, outcome: :refused}}

    assert {:asked, _asked} =
             Call.run(ctx.caller, "hub_test:project:update", %{"id" => ctx.project.id})

    assert_received {[:mishka_cms, :automation_hub, :rule, :capped], ^ref, %{count: 1},
                     %{tool: "hub_test:project:update", cap: :ask, source: :plugin}}

    reasons =
      HubCall
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(&{&1.tool, &1.outcome, &1.reason})

    assert {"hub_test:project:create", :refused, "rule:plugin"} in reasons
    assert {"hub_test:project:update", :asked, "rule:plugin"} in reasons
    refute Enum.any?(reasons, fn {_tool, _outcome, reason} -> reason =~ "Add a project" end)
  end

  test "a check adds Ask first and cannot take the rules' Ask first away", ctx do
    :ok = plug_in("hub:checks", HubAskCheck)

    assert {:asked, _asked} = Call.run(ctx.caller, "hub_test:project:read", %{})
    assert_received {:hub_check_saw, "hub_test:project:read", %{cap: :alone}, false}

    assert {:asked, _asked} =
             Call.run(ctx.caller, "hub_test:project:update", %{"id" => ctx.project.id})

    assert_received {:hub_check_saw, "hub_test:project:update", %{cap: :ask, source: :plugin},
                     true}
  end

  test "reading the rules makes no query, and a call reads what it read before", ctx do
    assert {%Rules{}, []} = queries(fn -> Rules.of(ctx.site.id) end)

    {_found, by_describe} = queries(fn -> Catalog.describe(ctx.caller, "rules", "x.y") end)
    {_found, by_verdict} = queries(fn -> Catalog.verdict_of(ctx.caller, "rules", "x.y") end)
    assert by_verdict == by_describe
  end
end
