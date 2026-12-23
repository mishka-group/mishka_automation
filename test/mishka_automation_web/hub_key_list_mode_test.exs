# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubKeyListModeTest do
  @moduledoc """
  A key may choose how its tools are sent (ADR 0035 point 6): `MishkaAutomation.HubClient`'s
  `list_mode`, nil to follow its MCP, `:search` or `:full` always. The door hands the key's group
  with that choice, so `tools/list` follows it; "Change its access" changes it, and the next call
  uses it.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.Hub.{Auth, Group}
  alias MishkaAutomation.HubClient
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @keys "admin:dashboard:automation:hub:keys"
  @manage "admin:dashboard:automation:hub:manage"
  @area "admin:dashboard:automation:project"
  @workflow "admin:dashboard:automation:workflow"
  @picked ["workflows.read", "hub_test:project:read"]
  @door ~w(call_tool decision_add_line decision_status decision_take_back describe_tool find_tools lua_docs lua_eval)

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!([@manage, @keys, @area, @workflow], site_id: site.id)

    hub_mcp!(key: "duo", tools: @picked, actor: admin, tenant: site.id)
    hub_mcp!(key: "found", tools: @picked, list_mode: :search, actor: admin, tenant: site.id)

    %{admin: admin, site: site}
  end

  defp key!(ctx, group, attrs \\ []),
    do: hub_key!([group: group, actor: ctx.admin, tenant: ctx.site.id] ++ attrs)

  defp picks(client) do
    {200, %{"tools" => tools}} =
      build_conn_for_host()
      |> call_hub(client.__metadata__.token, client.group, "tools/list")
      |> hub_answer()

    tools |> Enum.map(& &1["name"]) |> Kernel.--(@door) |> Enum.sort()
  end

  test "a key with no choice follows its MCP", ctx do
    assert %HubClient{list_mode: nil} = key = key!(ctx, "duo")
    assert picks(key) == ["hub_test__project__read", "workflows-read"]
    assert ctx |> key!("found") |> picks() == []
  end

  test "a key's own choice wins over its MCP's, both ways", ctx do
    searched = key!(ctx, "duo", list_mode: :search)
    assert picks(searched) == []
    assert {:ok, %{tool_group: %Group{mode: :search, list: :search}}} = Auth.caller_of(searched)

    full = key!(ctx, "found", list_mode: :full)
    assert picks(full) == ["hub_test__project__read", "workflows-read"]
    assert {:ok, %{tool_group: %Group{mode: :full, list: :full}}} = Auth.caller_of(full)
  end

  test "Change its access changes the choice, and the next call uses it", ctx do
    key = key!(ctx, "duo")
    assert picks(key) != []

    assert {:ok, %HubClient{list_mode: :search}} =
             key
             |> Ash.Changeset.for_update(:change_scope, %{list_mode: :search, why: "Too long"},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.update()

    assert picks(key) == []
  end

  test "a key takes only search or the full list", ctx do
    assert {:error, %Ash.Error.Invalid{}} =
             HubClient
             |> Ash.Changeset.for_create(:issue, %{name: "auto", group: "duo", list_mode: :auto},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.create()
  end
end
