# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.LuaSectionsTest do
  @moduledoc """
  Code mode follows the MCP (ADR 0035): an MCP of whole sections has the `cms.*` tree of its own
  tools only, a tool outside it is `not_found` in a script, a leave-out removes its path, a tool an
  extension adds shows at once, and a read-only MCP's tree has no write. Written with the kit
  an extension's suite uses (`MishkaAutomation.Test.HubLua.mcp!/2`).
  """
  # Plugins on "hub:tools" and the kept surfaces belong to the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Hub.Lua.Docs
  alias MishkaCmsCore.Install.Extensions

  @moduletag :capture_log

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    master =
      MishkaCmsCore.Test.Admin.create_admin(
        "lua-sect-#{System.unique_integer([:positive])}@example.com"
      )

    %{site: site, master: master}
  end

  defp spaces(caller), do: for(%{"name" => name} <- lua_docs(caller)["namespaces"], do: name)

  defp core_less_runtime(ctx, opts \\ []),
    do:
      mcp!(
        ctx.master,
        [
          site_id: ctx.site.id,
          apps: [:mishka_cms_core],
          excludes: ["runtime:*"],
          reads_only: false
        ] ++
          opts
      )

  test "one person on two MCPs gets two trees in the same minute", ctx do
    {_core, core} = core_less_runtime(ctx)

    {_auto, auto} =
      mcp!(ctx.master, site_id: ctx.site.id, apps: [:mishka_automation], reads_only: false)

    core_spaces = spaces(core)
    auto_spaces = spaces(auto)

    assert core_spaces != [] and auto_spaces != []
    assert MapSet.disjoint?(MapSet.new(core_spaces), MapSet.new(auto_spaces))
    refute "cms.runtime" in core_spaces
    assert %{"status" => "ok", "result" => true} = lua_eval(core, "return cms.runtime == nil")
  end

  test "a tool outside the MCP is not found in a script and is in its calls", ctx do
    {_core, core} = core_less_runtime(ctx)
    [outside | _] = for tool <- Catalog.tools(), tool.app == :mishka_automation, do: tool.name

    answer = lua_eval(core, ~s|return hub.call("#{outside}", {})|)

    assert %{"calls" => [%{"tool" => ^outside, "status" => "refused", "reason" => "not_found"}]} =
             answer
  end

  test "a leave-out removes its path", ctx do
    {_core, core} = core_less_runtime(ctx)

    [runtime | _] =
      for tool <- Catalog.tools(), String.starts_with?(tool.name, "runtime:"), do: tool.name

    assert_hidden(core, runtime)
  end

  test "a tool an extension plugs in shows in the tree at once, with nothing forgotten", ctx do
    :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubShopTools)

    {_shop, shop} =
      mcp!(ctx.master,
        site_id: ctx.site.id,
        apps: [:mishka_automation_hub_shop],
        reads_only: false
      )

    late = Docs.path("hub_shop.my_receipts")
    assert %{"status" => "ok", "result" => true} = lua_eval(shop, "return #{lookup(late)} == nil")

    :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubShopLateTools)

    assert %{"status" => "ok", "result" => false} =
             lua_eval(shop, "return #{lookup(late)} == nil")
  end

  test "a read-only MCP's tree has no write", ctx do
    {_core, core} = core_less_runtime(ctx, reads_only: true, key: "core-read")
    names = core |> Catalog.for("core-read") |> Enum.map(& &1.name)

    assert names != []
    assert Enum.all?(core |> Catalog.for("core-read"), &(&1.risk == :read))
  end

  test "the tool case's sections_mcp! calls a tool of the MCP and refuses one outside it", ctx do
    {_core, core} =
      MishkaAutomation.Test.HubToolCase.sections_mcp!(ctx.master,
        site_id: ctx.site.id,
        apps: [:mishka_cms_core],
        reads_only: true
      )

    [outside | _] = for tool <- Catalog.tools(), tool.app == :mishka_automation, do: tool.name

    assert {:error, :not_found} = Catalog.verdict_of(core, core.group, outside)
  end

  defp lookup(path) do
    [root | keys] = String.split(path, ".")
    Enum.reduce(keys, root, fn key, read -> "(#{read} or {})[#{inspect(key)}]" end)
  end
end
