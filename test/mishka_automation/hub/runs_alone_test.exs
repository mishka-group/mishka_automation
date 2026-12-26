# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RunsAloneTest do
  @moduledoc """
  A site's "On its own" for an outside server's tool (ADR 0046), against a real MCP server on this
  machine: it stands on the tool the person saw, and once the server changes any part of it the tool
  asks first in the hub and in a workflow's step until a person chooses again. A choice kept before
  there were marks stands on the tool as the site had it. Whoever may change a tool is told once, and
  only when a live workflow uses it.
  """
  # The settings' memory is the node's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Hub.{Call, Rules}
  alias MishkaAutomation.{HubCall, HubServer, Run, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{HubLua, OutsideServer}
  alias MishkaAutomationWeb.Library.ToolChanges
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Notify.Notification

  @close "outside:issues:close_issue"
  @key "automation.tools.alone"

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    outside =
      OutsideServer.start!(
        tools: [listed()],
        answer: fn name, _args, _headers -> {:ok, "ran " <> name} end
      )

    %{outside: outside, server: add!(ctx, outside)}
  end

  defp listed(opts \\ []),
    do: OutsideServer.tool("close_issue", Keyword.merge([description: "Closes an issue."], opts))

  defp add!(ctx, outside) do
    attrs = %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"}

    server =
      HubServer |> Ash.Changeset.for_create(:add, attrs, opts(ctx)) |> Ash.create!()

    drain()
    server
  end

  defp relisted!(ctx, tools) do
    OutsideServer.set!(ctx.outside, :tools, tools)
    act!(ctx, :refresh)
  end

  defp act!(ctx, action, input \\ %{}) do
    HubServer
    |> Ash.get!(ctx.server.id, opts(ctx))
    |> Ash.Changeset.for_update(action, input, opts(ctx))
    |> Ash.update!()
  end

  defp tool(ctx), do: Tools.of(@close, ctx.site.id)

  defp choose!(ctx, policy, seen \\ nil) do
    from = StandIns.policy_of(tool(ctx), StandIns.tool_policies(ctx.site.id))
    seen = seen || tool(ctx)
    :ok = ToolChanges.policy(ctx.admin, ctx.site.id, seen, from, policy, "We trust it")
  end

  defp call(ctx) do
    ctx.admin
    |> HubLua.caller(ctx.site.id, read_only: false)
    |> Call.run(@close, %{})
    |> elem(0)
  end

  # A choice kept before a mark was kept with it.
  defp unmarked!(ctx) do
    {:ok, _none} = MishkaAutomation.Settings.Store.put(ctx.admin, ctx.site.id, @key, %{})
    assert StandIns.tools_alone(ctx.site.id) == %{}
    :ok
  end

  defp live!(ctx) do
    draft = %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "close",
          "group" => "main",
          "name" => "Close it",
          "type" => "cms.tool_call",
          "settings" => %{"tool" => @close, "args" => %{}}
        }
      ]
    }

    %{name: "Close it", project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx)).state
  end

  defp rights!(user, names) do
    ids = Enum.map(names, &named_permission!(&1).id)

    user
    |> Ash.Changeset.for_update(:assign_permissions, %{permission_ids: ids},
      authorize?: false,
      tenant: user.site_id
    )
    |> Ash.update!()
    |> Ash.load!([:permissions], authorize?: false, tenant: user.site_id)
  end

  defp told(ctx, person \\ nil) do
    id = (person || ctx.admin).id

    Notification
    |> Ash.Query.filter(user_id == ^id and type == "automation:tool:changed")
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  for {part, change} <- [
        schema: [schema: %{"type" => "object", "properties" => %{"all" => %{}}}],
        description: [description: "Closes every issue."],
        hint: [annotations: %{"openWorldHint" => true}]
      ] do
    test "asks first again once the server changes its #{part}, until a person chooses again",
         ctx do
      choose!(ctx, :alone)
      assert call(ctx) == :ok

      relisted!(ctx, [listed(unquote(Macro.escape(change)))])
      assert tool(ctx).claim.alone_changed == [unquote(part)]
      assert call(ctx) == :asked

      assert %{cap: :ask, source: :policy} =
               ctx.site.id |> Rules.of() |> Rules.verdict(tool(ctx), nil, nil)

      choose!(ctx, :alone)
      assert tool(ctx).claim.alone_changed == []
      assert call(ctx) == :ok
    end
  end

  test "says why in the call log, and the same tool listed again still runs alone", ctx do
    choose!(ctx, :alone)
    relisted!(ctx, [OutsideServer.tool("another"), listed()])
    assert call(ctx) == :ok

    relisted!(ctx, [listed(description: "Closes every issue.")])
    assert call(ctx) == :asked

    assert [%{reason: "policy:changed"}] =
             HubCall
             |> Ash.Query.filter(outcome == :asked)
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "asks first at the server's new address, and on another server of the same prefix", ctx do
    choose!(ctx, :alone)
    moved = OutsideServer.start!(tools: [listed()])
    act!(ctx, :edit, %{url: moved.url})
    assert tool(ctx).claim.alone_changed == [:server]
    assert call(ctx) == :asked

    act!(ctx, :remove, %{why: "Replaced"})
    add!(ctx, ctx.outside)
    assert call(ctx) == :asked
  end

  test "a person who saw the tool as it was lets that one run alone, not the changed one", ctx do
    seen = tool(ctx)
    relisted!(ctx, [listed(description: "Closes every issue.")])
    choose!(ctx, :alone, seen)
    assert call(ctx) == :asked
  end

  test "a stricter choice, or none, keeps no mark, and an Undo never lets a changed tool run alone",
       ctx do
    choose!(ctx, :alone)
    assert %{@close => %{"schema" => _hash}} = StandIns.tools_alone(ctx.site.id)

    relisted!(ctx, [listed(description: "Closes every issue.")])
    assert StandIns.own_tool_policy(ctx.site.id, tool(ctx)) == :ask

    for policy <- [:never, :alone, nil] do
      choose!(ctx, policy)
      assert is_map_key(StandIns.tools_alone(ctx.site.id), @close) == (policy == :alone)
    end
  end

  test "a tool with no mark of what the person saw is not let run alone", ctx do
    assert {:error, :refused} =
             StandIns.set_tool_policy(ctx.admin, ctx.site.id, %{tool(ctx) | mark: nil}, :alone)

    assert StandIns.tool_policies(ctx.site.id) == %{}
  end

  describe "a choice kept before there were marks" do
    setup ctx do
      choose!(ctx, :alone)
      unmarked!(ctx)
    end

    test "holds, and takes the mark of the tool as the site had it at the next check", ctx do
      assert call(ctx) == :ok
      act!(ctx, :check)
      assert %{@close => %{"schema" => _hash}} = StandIns.tools_alone(ctx.site.id)
      assert call(ctx) == :ok
      assert told(ctx) == []
    end

    test "asks first when the next look finds another tool", ctx do
      relisted!(ctx, [listed(description: "Closes every issue.")])
      assert tool(ctx).claim.alone_changed == [:description]
      assert call(ctx) == :asked
    end

    test "asks first when the server's address changes before any look", ctx do
      moved = OutsideServer.start!(tools: [listed()])
      act!(ctx, :edit, %{url: moved.url})
      assert call(ctx) == :asked
    end
  end

  describe "whoever may change a tool" do
    setup ctx, do: choose!(ctx, :alone)

    test "is told once when a live workflow uses it, whose step then waits for a person", ctx do
      workflow = live!(ctx)
      assert run!(ctx, workflow) == :succeeded

      relisted!(ctx, [listed(description: "Closes every issue.")])
      assert run!(ctx, workflow) == :waiting
      assert [notice] = told(ctx)
      assert unmarked(notice.body) =~ @close
      assert notice.link =~ "tab=policy"

      relisted!(ctx, [listed(description: "Closes every issue, again.")])
      act!(ctx, :check)
      assert [_the_same] = told(ctx)
    end

    test "and the master who chose it are told, once each, and no other master", ctx do
      chooser = create_user_with_permissions!(["admin:dashboard:*"])
      other = create_user_with_permissions!(["admin:dashboard:*"])
      choose!(ctx, :ask)

      :ok =
        ToolChanges.policy(chooser, ctx.site.id, tool(ctx), :ask, :alone, "It is ours")

      live!(ctx)
      relisted!(ctx, [listed(description: "Closes every issue.")])

      assert [_one] = told(ctx)
      assert [notice] = told(ctx, chooser)
      assert unmarked(notice.body) =~ @close
      assert told(ctx, other) == []
    end

    test "a person who chose it is told while they may manage the hub, and not after", ctx do
      settings = "admin:dashboard:automation:settings"
      hub = "admin:dashboard:automation:hub:manage"
      chooser = create_user_with_permissions!([settings, hub], site_id: ctx.site.id)
      live!(ctx)

      for {rights, count} <- [{[settings, hub], 1}, {[hub], 2}, {[], 2}] do
        person = rights!(chooser, [settings, hub])
        choose!(ctx, :ask)

        :ok = ToolChanges.policy(person, ctx.site.id, tool(ctx), :ask, :alone, "It is ours")
        rights!(chooser, rights)
        relisted!(ctx, [listed(description: "Closes every issue, #{inspect(rights)}.")])
        assert length(told(ctx, chooser)) == count
      end

      assert length(told(ctx)) == 3
    end

    test "is not told when no live workflow uses it", ctx do
      relisted!(ctx, [listed(description: "Closes every issue.")])
      assert call(ctx) == :asked
      assert told(ctx) == []
    end

    test "is not told of a tool that asked first already", ctx do
      live!(ctx)
      choose!(ctx, :ask)
      relisted!(ctx, [listed(description: "Closes every issue.")])
      assert told(ctx) == []
    end
  end
end
