# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRowRulesTest do
  @moduledoc """
  The rules an MCP and a key keep on their own row (#193, stage 4): a key with
  `%{tool: "*", cap: :read_only}` lists only reads and a change called by name is not found, one
  log row, nothing ran; a Never on one key leaves the next request of another key running the
  tool; an MCP's Never holds for every key of it; a rule that does not build is refused; a change
  is told live and on telemetry; and a request reads the rules with no query more.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.{HubCall, HubClient, HubMcp}
  alias MishkaAutomation.Resources.Changes.HubRuleChanged
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  require Ash.Query

  @keys "admin:dashboard:automation:hub:keys"
  @manage "admin:dashboard:automation:hub:manage"
  @area "admin:dashboard:automation:project"
  @picked ["hub_test:project:read", "hub_test:project:create"]
  @door ~w(call_tool decision_status describe_tool find_tools lua_docs lua_eval)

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

  test "a read-only key by its rule lists only reads, and a change by name is not found", ctx do
    key = key!(ctx, [%{tool: "*", cap: :read_only}])

    assert listed(token(key)) == ["hub_test__project__read"]

    assert %{"errors" => [%{"code" => "not_found"}]} =
             call(token(key), "hub_test:project:create")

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

    assert %{"errors" => [%{"code" => "not_found"}]} =
             call(token(capped), "hub_test:project:create")

    assert %{"status" => status} = call(token(open), "hub_test:project:create")
    assert status in ["ok", "asked"]
  end

  test "an MCP's Never holds for every key of it", ctx do
    {:ok, _mcp} =
      ctx.mcp
      |> Ash.Changeset.for_update(
        :edit,
        %{rules: [%{tool: "hub_test:project:create", cap: :never}]},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update()

    assert listed(token(key!(ctx))) == ["hub_test__project__read"]
  end

  test "a rule that does not build is refused, and a kept rule gets an id", ctx do
    assert {:error, %Ash.Error.Invalid{}} =
             ctx.mcp
             |> Ash.Changeset.for_update(:edit, %{rules: [%{tool: "Shop Orders", cap: :never}]},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.update()

    assert {:error, %Ash.Error.Invalid{}} =
             ctx.mcp
             |> Ash.Changeset.for_update(:edit, %{rules: [%{tool: "*", cap: :alone}]},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.update()

    key = key!(ctx, [%{tool: "*", cap: :ask}])

    assert [%{"id" => id, "tool" => "*", "cap" => "ask"}] =
             Ash.get!(HubClient, key.id, tenant: ctx.site.id, authorize?: false).rules

    assert {:ok, _uuid} = Ecto.UUID.cast(id)
  end

  test "a key's rules change with why, told live and on telemetry", ctx do
    key = key!(ctx)
    :ok = Rules.follow(ctx.site.id)
    ref = watch_telemetry([HubRuleChanged.changed_event()])
    site_id = ctx.site.id

    {:ok, _key} =
      key
      |> Ash.Changeset.for_update(
        :change_scope,
        %{rules: [%{tool: "*", cap: :read_only}], why: "Reports only"},
        actor: ctx.admin,
        tenant: site_id
      )
      |> Ash.update()

    assert_receive {:hub_rules, ^site_id, :key}

    assert_received {[:mishka_cms, :automation_hub, :rule, :changed], ^ref, %{count: 1},
                     %{site_id: ^site_id, scope: :key, kind: :rule_added, cap: :read_only}}

    assert listed(token(key)) == ["hub_test__project__read"]

    {:ok, _mcp} =
      ctx.mcp
      |> Ash.Changeset.for_update(:edit, %{rules: [%{tool: "*", cap: :ask}]},
        actor: ctx.admin,
        tenant: site_id
      )
      |> Ash.update()

    assert_receive {:hub_rules, ^site_id, :mcp}
  end

  test "a request reads the row's rules with no query more", ctx do
    plain = key!(ctx)
    ruled = key!(ctx, [%{tool: "hub_test:project:create", cap: :never}, %{tool: "*", cap: :ask}])
    _warm = Rules.of(ctx.site.id)

    {_answer, before} = queries(fn -> listed(token(plain)) end)
    {_answer, now} = queries(fn -> listed(token(ruled)) end)
    assert length(now) == length(before)
  end

  test "a master on one site sets an MCP's rules as the site's admin does", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    # A master's edit names no tenant: the row is read as the master's form reads it.
    row = %{ctx.mcp | __metadata__: Map.delete(ctx.mcp.__metadata__, :tenant)}

    {:ok, mcp} =
      row
      |> Ash.Changeset.for_update(:master_edit, %{rules: [%{tool: "*", cap: :read_only}]},
        actor: master
      )
      |> Ash.update()

    assert [%{"cap" => "read_only"}] = mcp.rules

    assert [%{cap: :read_only, source: :mcp}] =
             Rules.from_kept(
               Ash.get!(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false).rules,
               :mcp
             )
  end
end
