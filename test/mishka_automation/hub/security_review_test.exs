# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SecurityReviewTest do
  @moduledoc """
  The security review of the hub's whole surface (#205, `docs/hub-security-review.md`), over
  every tool the suite's extensions give it, so a new tool is reviewed the day it lands:

    * no site action of a derived tool reads past its tenant unless it is in the reviewed list,
      each with the fence that keeps it to the site, and none writes another site's id;
    * the `site` option is a master's only, on every tool a site admin finds;
    * no tool's description names a secret input;
    * the editor's agents switch, and the kept rules' own rows, are not an agent's.
  """
  # The catalogue and the hub's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Hub.{Call, Catalog, Tool}
  alias MishkaCmsCore.Agent.Actions

  @moduletag :capture_log

  @policy "its read policy keeps a site user to rows of their own site (`site_id == actor(:site_id)`)"
  @globals "`SiteWithGlobals` keeps it to the tenant's rows and the global ones; a `site_id` argument names another site only for a master"
  @fenced %{
    "automation:receipt:get_by_receipt_id" =>
      "`ReceiptReader` answers not found for a receipt the reader may not read",
    "automation:hub_rule:archived" =>
      "`TenantContext`, `HubRuleScope` and its read policy keep it to the site's rules and All sites'",
    "builder:snippet:for_editor" => @globals,
    "builder:page_comment:for_editor" => @globals,
    "builder:agent_access:listed" =>
      "`BuilderAccess` filters to the documents of the person's site and the shared ones",
    "builder:agent_access:get_listed" =>
      "`BuilderAccess` filters to the documents of the person's site and the shared ones",
    "runtime:translation:tenant_read" =>
      "`TenantContext` and a filter on the tenant keep it to the site's rows and the global ones",
    "runtime:translation:tenant_get" =>
      "`TenantContext` and a filter on the tenant keep it to the site's rows and the global ones",
    "runtime:site:get_archived" => "`TenantContext` keeps it a master's",
    "runtime:site:archived" => "`TenantContext` keeps it a master's",
    "automation:skill:for_site" => @globals,
    "runtime:component:for_tenant_with_globals" => @globals,
    "runtime:component:get_for_tenant_with_globals" => @globals,
    "runtime:layout:for_tenant_with_globals" => @globals,
    "runtime:layout:get_for_tenant_with_globals" => @globals,
    "runtime:js_hook:for_tenant_with_globals" => @globals,
    "runtime:js_hook:get_for_tenant_with_globals" => @globals,
    "runtime:stylesheet:for_tenant_with_globals" => @globals,
    "runtime:stylesheet:get_for_tenant_with_globals" => @globals,
    "runtime:page_draft:by_source_page" => @policy,
    "runtime:layout_draft:by_source_layout" => @policy,
    "runtime:error_page_draft:by_source_error_page" => @policy,
    "accounts:user:picker_read" => @policy
  }

  setup do
    people!(["*"])
  end

  defp site_actions do
    for map <- Actions.all(),
        map.action != nil,
        Ash.Resource.Info.multitenancy_strategy(map.resource) == :attribute,
        do: {map, Ash.Resource.Info.action(map.resource, map.action)}
  end

  describe "one site never reaches another" do
    test "a site action that reads past its tenant is one the review fenced" do
      bypassing =
        for {map, %{multitenancy: tenancy}} <- site_actions(),
            tenancy in [:bypass, :bypass_all],
            into: MapSet.new(),
            do: map.name

      assert MapSet.difference(bypassing, MapSet.new(Map.keys(@fenced))) == MapSet.new(),
             "a site action reads past its tenant and nobody reviewed how it stays on one site"
    end

    test "no site action writes the site it is kept on" do
      writing =
        for {map, %{type: type}} <- site_actions(),
            type in [:create, :update, :action],
            attribute = Ash.Resource.Info.multitenancy_attribute(map.resource),
            attribute in Ash.Resource.Info.action_inputs(map.resource, map.action),
            do: map.name

      assert writing == []
    end

    test "the user picker, which reads past its tenant, shows a site admin no one of another site",
         ctx do
      ids =
        ctx.admin
        |> caller(ctx.site.id, group: "all", read_only: true)
        |> call_tool("accounts:user:picker_read")
        |> assert_allowed()
        |> Map.fetch!("records")
        |> Enum.map(& &1["id"])

      assert ctx.admin.id in ids
      refute ctx.stranger.id in ids
    end

    test "the site option is a master's only, on every tool a site admin finds", ctx do
      {:ok, _set} =
        MishkaCmsCore.Settings.put("automation.hub.calls_per_minute", 100_000,
          site_id: ctx.site.id
        )

      hub =
        caller(ctx.admin, ctx.site.id, group: "all", read_only: false, calls_a_minute: 100_000)

      found = Catalog.for(hub, "all")

      assert length(found) > 100

      for tool <- found do
        answer = Call.run(hub, tool.name, %{"site" => ctx.other.id})
        assert answer == {:refused, :site}, "#{tool.name}: #{inspect(answer)}"
      end
    end
  end

  test "no tool's description names a secret input" do
    for tool <- Catalog.tools(), tool.action != nil and is_nil(tool.server_id) do
      secret =
        tool.resource
        |> Ash.Resource.Info.action_inputs(tool.action)
        |> Enum.filter(&sensitive?(tool.resource, tool.action, &1))
        |> Enum.map(&to_string/1)

      shown = get_in(Tool.schema(tool), ["properties", "input", "properties"]) || %{}

      assert Map.take(shown, secret) == %{}, tool.name
    end
  end

  defp sensitive?(resource, action, name) do
    %{arguments: arguments} = Ash.Resource.Info.action(resource, action)

    case Enum.find(arguments, &(&1.name == name)) || Ash.Resource.Info.attribute(resource, name) do
      %{sensitive?: true} -> true
      _plain -> false
    end
  end

  describe "what stays a person's" do
    test "an agent never turns the editor's agents on, for a site admin or a master", ctx do
      for user <- [ctx.admin, ctx.master] do
        assert {:refused, {:person, _line}} =
                 user
                 |> caller(ctx.site.id, group: "all", read_only: false)
                 |> Call.run("builder:agent_access:turn_on", %{"input" => %{}}, asked: true)
      end
    end

    test "the kept rules' own rows are no tool at all" do
      names = MapSet.new(Catalog.tools(), & &1.name)

      for action <- ~w(kept every_kept keep rewrite put_back take_away forget),
          do: refute(MapSet.member?(names, "automation:hub_rule:" <> action))
    end
  end
end
