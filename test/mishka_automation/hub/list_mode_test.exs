# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ListModeTest do
  @moduledoc """
  How an MCP sends its tools: its own choice (`list_mode`: Auto, Always search, Always the full
  list), then the site's tool list budget, then the host's `:hub_full_budget`, in that order
  (`MishkaAutomation.Hub.Protocol.Full.as_listed/3`), with no query.
  """
  # The host's budget is application env, which every test reads.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hooks.HubMadeGroups
  alias MishkaAutomation.Hub.{Catalog, Group}
  alias MishkaAutomation.Hub.Protocol.Full
  alias MishkaAutomation.HubMcp
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings

  @manage "admin:dashboard:automation:hub:manage"

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!([@manage], site_id: site.id)
    before = Application.get_env(:mishka_automation, :hub_full_budget, :unset)

    on_exit(fn ->
      case before do
        :unset -> Application.delete_env(:mishka_automation, :hub_full_budget)
        value -> Application.put_env(:mishka_automation, :hub_full_budget, value)
      end
    end)

    tools = Catalog.tools() |> Enum.reject(&(&1.open_to == :master)) |> Enum.take(3)
    %{site: site, admin: admin, tools: tools}
  end

  defp full(list \\ :auto) do
    {:ok, group} = Group.builder(%{key: "x", label: "X", mode: :full, list: list})
    group
  end

  defp host(budget), do: Application.put_env(:mishka_automation, :hub_full_budget, budget)

  defp site_budget(site, budget), do: Settings.put(Full.budget_key(), budget, site_id: site.id)

  test "the host's budget decides an Auto MCP when the site sets none", ctx do
    host(1)
    assert %Group{mode: :search} = Full.as_listed(full(), ctx.tools, ctx.site.id)

    host(10_000_000)
    assert %Group{mode: :full} = Full.as_listed(full(), ctx.tools, ctx.site.id)

    host(nil)
    assert Full.budget(ctx.site.id) == nil
    assert %Group{mode: :full} = Full.as_listed(full(), ctx.tools, ctx.site.id)
  end

  test "the site's budget wins over the host's, and 0 there is no limit", ctx do
    host(10_000_000)
    site_budget(ctx.site, 1)
    assert Full.budget(ctx.site.id) == 1
    assert %Group{mode: :search} = Full.as_listed(full(), ctx.tools, ctx.site.id)

    host(1)
    site_budget(ctx.site, 0)
    assert Full.budget(ctx.site.id) == nil
    assert %Group{mode: :full} = Full.as_listed(full(), ctx.tools, ctx.site.id)

    other = create_site!()
    assert %Group{mode: :search} = Full.as_listed(full(), ctx.tools, other.id)
  end

  test "the MCP's own choice wins over every budget", ctx do
    host(1)
    assert %Group{mode: :full} = Full.as_listed(full(:full), ctx.tools, ctx.site.id)

    host(10_000_000)
    assert %Group{mode: :search} = Full.as_listed(full(:search), ctx.tools, ctx.site.id)
  end

  test "an MCP keeps its choice, and its group carries it", ctx do
    names = Enum.map(ctx.tools, & &1.name)

    assert {:ok, %HubMcp{list_mode: :auto} = mcp} =
             HubMcp
             |> Ash.Changeset.for_create(:add, %{key: "lists", name: "Lists", tools: names},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.create()

    assert %{mode: :full, list: :auto} = HubMadeGroups.group(mcp)

    assert {:ok, %HubMcp{list_mode: :search} = mcp} =
             mcp
             |> Ash.Changeset.for_update(:edit, %{list_mode: :search},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.update()

    assert %{mode: :search, list: :search} = HubMadeGroups.group(mcp)

    assert {:error, %Ash.Error.Invalid{}} =
             mcp
             |> Ash.Changeset.for_update(:edit, %{list_mode: :sometimes},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.update()
  end

  test "the site's budget is a row of the Limits page, starting at the host's", ctx do
    host(12_345)

    assert %{key: key, default: 12_345, min: 0} =
             ctx.site.id
             |> MishkaAutomation.Settings.SiteLimits.rows()
             |> Enum.find(&(&1.name == "hub.full_budget"))

    assert key == Full.budget_key()
  end

  test "a budget adds no query", ctx do
    site_budget(ctx.site, 5)
    ref = make_ref()
    pid = self()
    handler = "list-mode-queries-#{inspect(ref)}"

    :telemetry.attach(
      handler,
      [:mishka_automation, :repo, :query],
      fn _event, _m, _meta, _c ->
        send(pid, {ref, :query})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    _group = Full.as_listed(full(), ctx.tools, ctx.site.id)
    refute_received {^ref, :query}
  end
end
