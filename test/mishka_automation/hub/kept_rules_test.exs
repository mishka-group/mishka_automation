# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.KeptRulesTest do
  @moduledoc """
  The rules a person keeps (#193, stage 3): a master's rule on All sites binds every site and a
  site cannot take it away; a site's Never binds only that site; a site's person writes only their
  own site's; taking a rule away needs a reason; every change is one line of the activity log, one
  live message and one telemetry event.
  """
  # The test tools are a plugin on a global event, and All sites' setting is every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Catalog, Rule, Rules}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Resources.Changes.HubRuleChanged
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaAutomation.ToolChange
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  require Ash.Query

  @update "hub_test:project:update"
  @manage "admin:dashboard:automation:hub:manage"

  setup do
    # All sites' rules live in the settings cache outside the test's transaction.
    on_exit(fn -> Kept.forget(nil) end)
    :ok = plug_in(Operation.event(), HubOperations)
    site = create_site!()
    other = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    %{
      site: site,
      other: other,
      master: create_user_with_permissions!(["admin:dashboard:*"]),
      admin: create_user_with_permissions!([@manage], site_id: site.id),
      viewer: create_user_with_permissions!(["admin:dashboard:automation:hub"], site_id: site.id)
    }
  end

  defp tool(name), do: Enum.find(Catalog.tools(), &(&1.name == name))

  defp cap(site_id, name), do: site_id |> Rules.of() |> Rules.verdict(tool(name), nil)

  defp lines(site_id) do
    ToolChange
    |> Ash.Query.filter(kind in [:rule_added, :rule_removed])
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  test "a master's rule on All sites binds every site, and a site cannot take it away", ctx do
    assert {:ok, %Rule{source: :master, id: id}} =
             Rules.add(ctx.master, nil, %{tool: "hub_test:project:*", cap: :never})

    assert %{cap: :never, source: :master} = cap(ctx.site.id, @update)
    assert %{cap: :never, source: :master} = cap(ctx.other.id, @update)

    assert {:error, error} = Rules.remove(ctx.admin, ctx.site.id, id, "We need it")
    assert Exception.message(error) =~ "keeps no rule of that id"
    assert %{cap: :never} = cap(ctx.site.id, @update)

    assert :ok = Rules.remove(ctx.master, nil, id, "Open again")
    assert %{cap: :ask, source: :default} = cap(ctx.site.id, @update)
  end

  test "a site's Never binds only that site", ctx do
    assert {:ok, %Rule{source: :site}} =
             Rules.add(ctx.admin, ctx.site.id, %{tool: @update, cap: :never})

    assert %{cap: :never, source: :site} = cap(ctx.site.id, @update)
    assert %{source: :default} = cap(ctx.other.id, @update)
    assert [%Rule{tool: @update}] = Kept.own(ctx.site.id, :site)
    assert Kept.own(nil, :master) == []

    assert {:ok, %Rule{source: :site}} =
             Rules.add(ctx.master, ctx.other.id, %{tool: @update, cap: :person, line: "Edit it"})

    assert %{cap: :person, line: "Edit it"} = cap(ctx.other.id, @update)
    assert %{cap: :never} = cap(ctx.site.id, @update)
  end

  test "a site's person changes only their own site's rules, and only with the hub's manage area",
       ctx do
    assert {:error, error} = Rules.add(ctx.admin, ctx.other.id, %{tool: @update, cap: :never})
    assert Exception.message(error) =~ "own site"

    assert {:error, %Ash.Error.Forbidden{}} =
             Rules.add(ctx.viewer, ctx.site.id, %{tool: @update, cap: :never})

    assert {:error, error} = Rules.add(ctx.admin, nil, %{tool: @update, cap: :never})
    assert Exception.message(error) =~ "own site"

    assert Kept.of(ctx.other.id) == []
  end

  test "a rule that covers no tool, or allows, or keeps many tools for a person with no line, is refused",
       ctx do
    assert {:error, error} = Rules.add(ctx.admin, ctx.site.id, %{tool: "nope:thing", cap: :never})
    assert Exception.message(error) =~ "covers no tool"

    assert {:error, _alone} = Rules.add(ctx.admin, ctx.site.id, %{tool: @update, cap: :alone})

    assert {:error, error} =
             Rules.add(ctx.admin, ctx.site.id, %{tool: "hub_test:*", cap: :person})

    assert Exception.message(error) =~ "Say what a person does"

    assert {:ok, %Rule{line: line}} =
             Rules.add(ctx.admin, ctx.site.id, %{tool: @update, cap: :person})

    assert is_binary(line) and line != ""
    assert lines(ctx.site.id) |> length() == 1
  end

  test "taking a rule away needs a reason, and leaves its line", ctx do
    {:ok, %Rule{id: id}} = Rules.add(ctx.admin, ctx.site.id, %{tool: @update, cap: :never})

    assert {:error, error} = Rules.remove(ctx.admin, ctx.site.id, id, "  ")
    assert Exception.message(error) =~ "Say why"
    assert %{cap: :never} = cap(ctx.site.id, @update)

    assert :ok = Rules.remove(ctx.admin, ctx.site.id, id, "Agents may update now")
    assert %{source: :default} = cap(ctx.site.id, @update)

    assert [
             %{kind: :rule_added, to: "never", tool: @update},
             %{kind: :rule_removed, from: "never", reason: "Agents may update now"}
           ] = ctx.site.id |> lines() |> Enum.sort_by(& &1.kind)
  end

  test "a change is told live, on telemetry and in the activity log", ctx do
    :ok = Rules.follow(ctx.site.id)
    ref = watch_telemetry([HubRuleChanged.changed_event()])
    site_id = ctx.site.id

    {:ok, _rule} = Rules.add(ctx.admin, site_id, %{tool: @update, cap: :never})
    assert_receive {:hub_rules, ^site_id, :site} = message
    assert Rules.changed?(message)

    assert_received {[:mishka_cms, :automation_hub, :rule, :changed], ^ref, %{count: 1},
                     %{site_id: ^site_id, scope: :site, kind: :rule_added, cap: :never}}

    {:ok, _rule} = Rules.add(ctx.master, nil, %{tool: @update, cap: :ask})
    assert_receive {:hub_rules, nil, :master}

    assert_received {[:mishka_cms, :automation_hub, :rule, :changed], ^ref, %{count: 1},
                     %{site_id: nil, scope: :all_sites}}
  end

  test "a plugin of hub:rules started is heard by a page that follows the rules", ctx do
    :ok = Rules.follow(ctx.site.id)
    :ok = plug_in("hub:rules", MishkaAutomation.Test.Hooks.HubRules)

    assert_receive %{channel: "event", status: :purge_create, data: "hub:rules"} = message
    assert Rules.changed?(message)
  end

  test "the activity log says what a rule does and links to the hub" do
    row = fn action, payload ->
      MishkaAutomation.Activity.ToolChanges.entry_from_row(%{
        "action" => action,
        "payload" => payload,
        "source_id" => @update,
        "event_id" => "1"
      })
    end

    added = row.("tool_rule_added", %{"tool" => @update, "to" => "person"})
    assert %{action: :tool_rule_added, severity: :info, link: link} = added
    assert added.message =~ "Only a person"
    assert link == MishkaAutomationWeb.Routes.hub_path()

    removed = row.("tool_rule_removed", %{"tool" => @update, "from" => "never", "reason" => "ok"})
    assert %{action: :tool_rule_removed, severity: :warn} = removed
    assert removed.message =~ "Why:"
  end

  test "the kept rules are read once a scope after a change, then from memory with no query",
       ctx do
    {:ok, _rule} = Rules.add(ctx.admin, ctx.site.id, %{tool: @update, cap: :never})
    {:ok, _rule} = Rules.add(ctx.master, nil, %{tool: "hub_test:*", cap: :ask})

    assert {_warm, [_all_sites, _site]} = queries(fn -> Rules.of(ctx.site.id) end)
    assert {%Rules{rules: rules}, []} = queries(fn -> Rules.of(ctx.site.id) end)

    assert for(%{source: source} <- rules, source != :plugin, do: source) |> Enum.sort() ==
             [:master, :site]
  end

  test "a change clears the memory of its own node once, however late the node's process hears it",
       ctx do
    # The process that keeps the memory answers nothing until the first read has kept the rules.
    :ok = :sys.suspend(Kept)
    on_exit(fn -> :sys.resume(Kept) end)
    {:ok, _rule} = Rules.add(ctx.admin, ctx.site.id, %{tool: @update, cap: :never})
    assert {_rules, [_site]} = queries(fn -> Kept.own(ctx.site.id, :site) end)

    :ok = :sys.resume(Kept)
    _heard = :sys.get_state(Kept)
    assert {[%Rule{cap: :never}], []} = queries(fn -> Kept.own(ctx.site.id, :site) end)

    # Another node's change still clears it.
    send(Kept, {:hub_rules_kept, ctx.site.id})
    _heard = :sys.get_state(Kept)
    assert {[%Rule{cap: :never}], [_site]} = queries(fn -> Kept.own(ctx.site.id, :site) end)
  end
end
