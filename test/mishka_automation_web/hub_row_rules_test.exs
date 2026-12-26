# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRowRulesTest do
  @moduledoc """
  The rules an MCP and a key keep (#193): rows of `MishkaAutomation.HubRule` with the row's id,
  read from memory. A key with `%{tool: "*", cap: :read_only}` lists only reads and a change
  called by name is not found, one log row, nothing ran; a Never on one key leaves the next
  request of another key running the tool; an MCP's Never holds for every key of it; a rule that
  does not build is refused; a change is told live and on telemetry, with a line of the activity
  log; a site admin reaches no other site's row and no revoked key; a row removed for good takes
  its rules; and a request reads the rules with no query more.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Hub.Rules.{Kept, Row}
  alias MishkaAutomation.{HubCall, HubMcp, HubRule}
  alias MishkaAutomation.Resources.Changes.HubRuleChanged
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  require Ash.Query

  @keys "admin:dashboard:automation:hub:keys"
  @manage "admin:dashboard:automation:hub:manage"
  @area "admin:dashboard:automation:project"
  @read "hub_test:project:read"
  @create "hub_test:project:create"
  @picked [@read, @create]
  # An MCP's rule added, once its rules are in memory: the row read as the person, the line's
  # checks and the rows written (measured before the line named its MCP; naming it adds none).
  @mcp_rule_queries 7
  @door ~w(call_tool decision_add_line decision_status decision_take_back describe_tool find_tools lua_docs lua_eval)

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!([@manage, @keys, @area], site_id: site.id)

    mcp =
      hub_mcp!(key: "rows", tools: @picked, reads_only: false, actor: admin, tenant: site.id)

    %{admin: admin, mcp: mcp}
  end

  defp key!(ctx, rules \\ []) do
    hub_key!(
      group: "rows",
      read_only: false,
      rules: rules,
      actor: ctx.admin,
      tenant: ctx.site.id
    )
  end

  defp token(key), do: key.__metadata__.token

  defp hub(token, method, params \\ %{}),
    do: build_conn_for_host() |> call_hub(token, "rows", method, params) |> hub_answer()

  defp listed(token) do
    {200, %{"tools" => tools}} = hub(token, "tools/list")
    Enum.sort(Enum.map(tools, & &1["name"]) -- @door)
  end

  defp call(token, name) do
    {200, %{"content" => [%{"text" => text} | _rest]}} =
      hub(token, "tools/call", %{
        "name" => "call_tool",
        "arguments" => %{
          "input" => %{"name" => name, "arguments" => %{"input" => %{"name" => "x"}}}
        }
      })

    Jason.decode!(text)
  end

  defp calls(ctx, client_id) do
    HubCall
    |> Ash.Query.filter(client_id == ^client_id)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "a read-only key by its rule lists only reads, and a change by name names the key's rule",
       ctx do
    key = key!(ctx, [%{tool: "*", cap: :read_only}])

    assert listed(token(key)) == ["hub_test__project__read"]

    assert %{"errors" => [%{"code" => "never", "message" => message}]} =
             call(token(key), "hub_test:project:create")

    assert message =~ "A rule of this access key says Never"

    assert [%{outcome: :refused}] = calls(ctx, key.id)

    assert MishkaAutomation.Project
           |> Ash.read!(tenant: ctx.site.id, authorize?: false)
           |> Enum.all?(&(&1.name != "x"))
  end

  test "a Never on one key leaves another key of the same MCP running the tool", ctx do
    capped = key!(ctx, [%{tool: "hub_test:project:create", cap: :never}])
    open = key!(ctx)

    assert listed(token(capped)) == ["hub_test__project__read"]
    assert "hub_test__project__create" in listed(token(open))

    assert %{"errors" => [%{"code" => "never"}]} =
             call(token(capped), "hub_test:project:create")

    assert %{"status" => status} = call(token(open), "hub_test:project:create")
    assert status in ["ok", "asked"]
  end

  test "an MCP's Never holds for every key of it", ctx do
    {:ok, _rules} =
      Row.add(ctx.admin, {:mcp, ctx.mcp.id}, [%{tool: "hub_test:project:create", cap: :never}])

    assert listed(token(key!(ctx))) == ["hub_test__project__read"]
  end

  test "a rule that does not build is refused, and a kept rule gets an id", ctx do
    assert {:error, %Ash.Error.Invalid{}} =
             Row.add(ctx.admin, {:mcp, ctx.mcp.id}, [%{tool: "Shop Orders", cap: :never}])

    assert {:error, %Ash.Error.Invalid{}} =
             Row.add(ctx.admin, {:mcp, ctx.mcp.id}, [%{tool: "*", cap: :alone}])

    assert Kept.of_row({:mcp, ctx.mcp.id}) == []

    key = key!(ctx, [%{tool: "*", cap: :ask}])
    assert [%{id: id, tool: "*", cap: :ask, source: :key}] = Kept.of_row({:key, key.id})
    assert {:ok, _uuid} = Ecto.UUID.cast(id)
  end

  test "a key's rules change, told live, on telemetry and in the activity log", ctx do
    key = key!(ctx)
    :ok = Rules.follow(ctx.site.id)
    ref = watch_telemetry([HubRuleChanged.changed_event()])
    site_id = ctx.site.id

    {:ok, [_rule]} = Row.add(ctx.admin, {:key, key.id}, [%{tool: "*", cap: :read_only}])

    assert_receive {:hub_rules, ^site_id, :key}

    assert_received {[:mishka_cms, :automation_hub, :rule, :changed], ^ref, %{count: 1},
                     %{site_id: ^site_id, scope: :key, kind: :rule_added, cap: :read_only}}

    assert listed(token(key)) == ["hub_test__project__read"]

    assert [%{kind: :rule_added, tool: "*"}] =
             Ash.read!(MishkaAutomation.ToolChange, tenant: site_id, authorize?: false)

    {:ok, _rules} = Row.add(ctx.admin, {:mcp, ctx.mcp.id}, [%{tool: "*", cap: :ask}])
    assert_receive {:hub_rules, ^site_id, :mcp}
  end

  test "a rule taken away lets go what waited for its tool; one added or put back asks for no pass",
       ctx do
    passes = fn ->
      Oban.Job
      |> MishkaAutomation.Repo.all()
      |> Enum.count(&(&1.worker == inspect(MishkaAutomation.Engine.Workers.ReleaseNeeding)))
    end

    {:ok, [rule]} = Row.add(ctx.admin, {:mcp, ctx.mcp.id}, [%{tool: @create, cap: :never}])
    assert passes.() == 0

    :ok = Row.remove(ctx.admin, {:mcp, ctx.mcp.id}, rule.id, "Agents may create again")
    assert passes.() == 1
  end

  test "an MCP's and a key's rule lines name where the rule is, kept with no query more", ctx do
    key = key!(ctx)
    {:ok, [_rule]} = Row.add(ctx.admin, {:key, key.id}, [%{tool: "*", cap: :read_only}])

    {:ok, [_warm]} = Row.add(ctx.admin, {:mcp, ctx.mcp.id}, [%{tool: @read, cap: :ask}])

    {{:ok, [rule]}, mcp_queries} =
      queries(fn -> Row.add(ctx.admin, {:mcp, ctx.mcp.id}, [%{tool: @create, cap: :never}]) end)

    {:ok, _site} = Rules.add(ctx.admin, ctx.site.id, %{tool: @read, cap: :never})

    :ok = Row.remove(ctx.admin, {:mcp, ctx.mcp.id}, rule.id, "Agents may create again")

    lines = Ash.read!(MishkaAutomation.ToolChange, tenant: ctx.site.id, authorize?: false)

    line = fn kind, tool, to ->
      Enum.find(lines, &(&1.kind == kind and &1.tool == tool and &1.to == to))
    end

    assert %{mcp_id: mcp_id, client_id: nil} = Enum.find(lines, &(&1.kind == :rule_removed))
    assert mcp_id == ctx.mcp.id
    assert %{client_id: client_id, mcp_id: nil} = line.(:rule_added, "*", "read_only")
    assert client_id == key.id
    assert %{mcp_id: nil, client_id: nil} = line.(:rule_added, @read, "never")
    assert length(mcp_queries) == @mcp_rule_queries

    entries =
      %{site_id: ctx.site.id, limit: 20, resource: to_string(MishkaAutomation.ToolChange)}
      |> MishkaCmsCore.Activity.Query.page()
      |> Enum.filter(&String.starts_with?(&1.id, "automation-tool-"))

    removed = Enum.find(entries, &(&1.action == :tool_rule_removed))
    assert unmarked(removed.message) =~ "On the MCP #{ctx.mcp.name}."

    assert removed.link ==
             MishkaAutomationWeb.Routes.hub_mcp_path(ctx.mcp.key, tab: "rules", site: ctx.site.id)

    on_key = Enum.find(entries, &(&1.action == :tool_rule_added and &1.source_id == "*"))
    assert unmarked(on_key.message) =~ "On the key #{key.name}."
    assert on_key.link == MishkaAutomationWeb.Routes.hub_client_path(key.id, "rules")

    on_site =
      Enum.find(
        entries,
        &(&1.action == :tool_rule_added and &1.source_id == @read and &1.message =~ "Never")
      )

    refute unmarked(on_site.message) =~ "On the"
    assert on_site.link == MishkaAutomationWeb.Routes.hub_path()
  end

  test "a site admin reaches no other site's row, and a revoked key's rules stay as they are",
       ctx do
    other = MishkaCmsCore.Test.Factory.create_site!()
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
    stranger = create_user_with_permissions!([@manage, @keys, @area], site_id: other.id)

    assert {:error, _not_found} =
             Row.add(stranger, {:mcp, ctx.mcp.id}, [%{tool: "*", cap: :never}])

    assert {:error, %Ash.Error.Invalid{}} =
             MishkaAutomation.ToolChange
             |> Ash.Changeset.for_create(
               :rule,
               %{kind: :rule_added, rule: %{tool: "*", cap: :never}, mcp_id: ctx.mcp.id},
               actor: stranger,
               tenant: other.id
             )
             |> Ash.create()

    assert Kept.of_row({:mcp, ctx.mcp.id}) == []

    key = key!(ctx)

    key
    |> Ash.Changeset.for_update(:revoke, %{why: "Done"}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()

    assert {:error, %Ash.Error.Invalid{}} =
             Row.add(ctx.admin, {:key, key.id}, [%{tool: "*", cap: :never}])
  end

  test "a rule of a key is loosened by whoever could make that key, and tightened by any manager",
       ctx do
    wider =
      create_user_with_permissions!([@manage, @keys, @area, "admin:dashboard:blog"],
        site_id: ctx.site.id
      )

    master = create_user_with_permissions!(["admin:dashboard:*"])
    theirs = {:key, key!(%{ctx | admin: wider}).id}

    change = fn actor, row, rule, cap ->
      Row.run(actor, row, %{kind: :rule_changed, rule_id: rule.id, cap: cap, reason: "Less"})
    end

    refused = fn {:error, %Ash.Error.Invalid{errors: [error | _rest]}} ->
      assert error.field == :rule
      assert unmarked(error.message) =~ "acts as someone who may do more than you"
    end

    {:ok, [rule]} = Row.add(ctx.admin, theirs, [%{tool: "*", cap: :read_only}])

    refused.(Row.remove(ctx.admin, theirs, rule.id, "Free again"))
    refused.(change.(ctx.admin, theirs, rule, :ask))
    # A tool that changes something was Never under Read only.
    refused.(
      Row.run(ctx.admin, theirs, %{
        kind: :rule_changed,
        rule_id: rule.id,
        cap: :person,
        line: "Asks",
        reason: "Less"
      })
    )

    assert [%{cap: :read_only}] = Kept.of_row(theirs)

    assert {:ok, _line} = change.(ctx.admin, theirs, rule, :never)
    assert {:ok, _line} = change.(master, theirs, rule, :ask)
    assert :ok = Row.remove(wider, theirs, rule.id, "Mine")
    assert :ok = Row.restore(ctx.admin, theirs, rule.id)
    assert :ok = Row.remove(master, theirs, rule.id, "Done")

    own = {:key, key!(ctx).id}
    {:ok, [rule]} = Row.add(ctx.admin, own, [%{tool: "*", cap: :never}])
    assert {:ok, _line} = change.(wider, own, rule, :ask)
    assert :ok = Row.remove(ctx.admin, own, rule.id, "Mine")
  end

  test "an MCP removed for good takes its rules with it", ctx do
    {:ok, [rule]} = Row.add(ctx.admin, {:mcp, ctx.mcp.id}, [%{tool: "*", cap: :ask}])

    ctx.mcp
    |> Ash.Changeset.for_destroy(:remove, %{why: "Closed"}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.destroy!()

    assert [%{id: _id}] = Kept.of_row({:mcp, ctx.mcp.id})

    HubMcp
    |> Ash.get!(ctx.mcp.id, action: :archived, tenant: ctx.site.id, authorize?: false)
    |> Ash.Changeset.for_destroy(:permanent_destroy, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.destroy!()

    assert {:error, _gone} = Ash.get(HubRule, rule.id, authorize?: false, tenant: ctx.site.id)
  end

  test "a request reads the row's rules from memory, with no query more", ctx do
    plain = key!(ctx)
    ruled = key!(ctx, [%{tool: "hub_test:project:create", cap: :never}, %{tool: "*", cap: :ask}])
    {:ok, _rules} = Row.add(ctx.admin, {:mcp, ctx.mcp.id}, [%{tool: "*", cap: :ask}])
    _warm = {Rules.of(ctx.site.id), listed(token(plain)), listed(token(ruled))}

    read = %{
      "name" => "call_tool",
      "arguments" => %{"input" => %{"name" => "hub_test:project:read"}}
    }

    {_answer, before} = queries(fn -> listed(token(plain)) end)
    {_answer, now} = queries(fn -> listed(token(ruled)) end)
    {_answer, called_before} = queries(fn -> hub(token(plain), "tools/call", read) end)
    {_answer, called_now} = queries(fn -> hub(token(ruled), "tools/call", read) end)

    assert length(now) == length(before)
    assert length(called_now) == length(called_before)
    refute "mishka_automation_hub_rules" in (now ++ called_now)
  end

  test "a master on one site sets an MCP's rules as the site's admin does", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    {:ok, [%{cap: :read_only}]} =
      Row.add(master, {:mcp, ctx.mcp.id}, [%{tool: "*", cap: :read_only}])

    assert [%{cap: :read_only, source: :mcp}] = Kept.of_row({:mcp, ctx.mcp.id})
    assert [%{site_id: site_id}] = Ash.read!(HubRule, tenant: ctx.site.id, authorize?: false)
    assert site_id == ctx.site.id
  end
end
