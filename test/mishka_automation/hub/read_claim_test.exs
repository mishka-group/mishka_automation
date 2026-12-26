# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ReadClaimTest do
  @moduledoc """
  An outside server's word that its tool only reads (ADR 0046), against a real MCP server on this
  machine: the tool is a change in every door (the hub, code mode, the workflow step, the AI agent
  step, the Library) until a person of the site confirms it, for that site only, and again once the
  server changes any part of it. A tool the server says deletes is never taken for a read.
  """
  # The hub's tool groups are plugins on global events, and the settings' memory is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua

  alias MishkaAutomation.AI.StepType.Agent
  alias MishkaAutomation.Hub.{Call, Catalog, Servers}
  alias MishkaAutomation.Hub.Servers.ReadClaim
  alias MishkaAutomation.{HubServer, Run, ToolChange, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaCmsCore.Install.Extensions

  @list "outside:issues:list_issues"
  @purge "outside:issues:purge"

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    outside =
      OutsideServer.start!(
        tools: [listed(), OutsideServer.tool("purge", annotations: purge_hints())],
        answer: fn name, _args, _headers -> {:ok, "ran " <> name} end
      )

    %{outside: outside, server: add!(ctx, outside)}
  end

  defp listed(opts \\ []),
    do:
      OutsideServer.tool(
        "list_issues",
        Keyword.merge([read: true, description: "Lists open issues."], opts)
      )

  defp purge_hints, do: %{"readOnlyHint" => true, "destructiveHint" => true}

  defp add!(ctx, outside, attrs \\ %{}) do
    server =
      HubServer
      |> Ash.Changeset.for_create(
        :add,
        Map.merge(%{name: "Issues", url: outside.url, auth: "none", prefix: "issues"}, attrs),
        opts(ctx)
      )
      |> Ash.create!()

    drain()
    server
  end

  # The server lists `tools` from now on, and the hub reads them.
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

  defp confirm!(ctx, actor \\ nil),
    do: OutsideServer.confirm!(@list, actor || ctx.admin, ctx.site.id)

  defp tool(ctx, name \\ @list), do: Tools.of(name, ctx.site.id)

  defp changes(ctx, caller_opts \\ []),
    do: caller(ctx.admin, ctx.site.id, [read_only: false] ++ caller_opts)

  defp names(caller), do: caller |> Catalog.for("all") |> Enum.map(& &1.name)

  defp reached?, do: match?(%{}, received_call())

  defp received_call do
    receive do
      {:outside_server, _port, %{method: "tools/call"} = call} -> call
    after
      0 -> nil
    end
  end

  # What each door does with the tool now: whether it takes it for a read.
  defp doors(ctx) do
    {:ok, plan} = agent_plan(ctx)

    %{
      library: tool(ctx).risk,
      hub: ctx |> changes() |> Call.run(@list, %{}) |> elem(0),
      read_only_key: ctx.admin |> caller(ctx.site.id) |> Call.run(@list, %{}) |> elem(0),
      lua: ctx |> changes() |> lua_eval(script()) |> Map.fetch!("status"),
      step: run!(ctx).state,
      agent: Agent.Tools.facts(plan)[@list].effect
    }
  end

  @a_change %{
    library: :outside,
    hub: :asked,
    read_only_key: :refused,
    lua: "asked",
    step: :waiting,
    agent: :outside
  }
  @a_read %{
    library: :read,
    hub: :ok,
    read_only_key: :ok,
    lua: "ok",
    step: :succeeded,
    agent: :none
  }

  defp script, do: ~s|return hub.call("#{@list}", {})|

  defp agent_plan(ctx) do
    Agent.Tools.plan(
      %{tools: [@list], ask_before: [], max_tool_calls: 3},
      %{
        actor: ctx.admin,
        site_id: ctx.site.id,
        level: 2,
        origin: %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}
      },
      [],
      nil
    )
  end

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Use a tool"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "use",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Use",
          "settings" => %{"tool" => @list, "args" => %{}}
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(2)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  describe "a tool whose server says it only reads" do
    test "is a change in every door until a person confirms it, and a read in every door then",
         ctx do
      assert %{says: :reads, confirmed?: false, by_id: nil, changed: []} = tool(ctx).claim
      assert doors(ctx) == @a_change
      refute reached?()
      refute @list in names(caller(ctx.admin, ctx.site.id))

      confirm!(ctx)

      assert %{confirmed?: true, by_id: by, at: at} = tool(ctx).claim
      assert by == ctx.admin.id
      assert {:ok, _at, 0} = DateTime.from_iso8601(at)
      assert doors(ctx) == @a_read
      assert @list in names(caller(ctx.admin, ctx.site.id))
    end

    test "is confirmed by a master on a site they picked, for that site only", ctx do
      other = automation_site(%{})
      :ok = Extensions.mark_installed!(other.site.id, :mishka_automation, "0.0.1")
      add!(other, ctx.outside)
      master = create_user_with_permissions!(["*"], [])

      confirm!(ctx, master)

      assert %{risk: :read, default: :alone, claim: %{by_id: by}} = tool(ctx)
      assert by == master.id
      assert {:ok, _answer} = master |> caller(ctx.site.id) |> Call.run(@list, %{})

      assert %{risk: :outside, default: :ask} = tool(other)
      assert {:refused, :not_found} = other.admin |> caller(other.site.id) |> Call.run(@list, %{})

      assert {:asked, _card} =
               other.admin |> caller(other.site.id, read_only: false) |> Call.run(@list, %{})
    end

    test "is not confirmed by another site's admin, a person without the area, or with no why",
         ctx do
      stranger = automation_site(%{})

      hub_only =
        create_user_with_permissions!(
          ["admin:dashboard:automation:hub", "admin:dashboard:automation:hub:manage"],
          site_id: ctx.site.id
        )

      for {actor, reason} <- [{stranger.admin, "Sure"}, {hub_only, "Sure"}, {ctx.admin, " "}] do
        input = %{
          tool: @list,
          kind: :reads_confirmed,
          reason: reason,
          subject: Map.from_struct(tool(ctx))
        }

        assert {:error, _refused} =
                 MishkaAutomation.change_tool(input, actor: actor, tenant: ctx.site.id)
      end

      assert %{risk: :outside, claim: %{confirmed?: false, by_id: nil}} = tool(ctx)
      assert [] = Ash.read!(ToolChange, tenant: ctx.site.id, authorize?: false)
    end

    test "keeps who and why in the activity log, and is a change again once that is taken back",
         ctx do
      confirm!(ctx)

      :ok =
        MishkaAutomationWeb.Library.ToolChanges.reads(ctx.admin, ctx.site.id, tool(ctx), false)

      assert %{risk: :outside, claim: %{confirmed?: false, by_id: nil, changed: []}} = tool(ctx)

      assert [
               %{kind: :reads_confirmed, tool: @list, reason: "Its docs say so"} = line,
               %{kind: :reads_withdrawn, tool: @list}
             ] =
               ToolChange
               |> Ash.Query.sort(at: :asc)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert line.by_id == ctx.admin.id
    end

    test "still follows the site's own rules: Ask first asks, Never refuses", ctx do
      confirm!(ctx)

      for {policy, outcome} <- [ask: :asked, never: :refused] do
        {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool(ctx), policy)
        assert ctx |> changes() |> Call.run(@list, %{}) |> elem(0) == outcome
      end

      refute reached?()
    end
  end

  describe "a confirmed tool its server changes" do
    setup ctx, do: confirm!(ctx)

    for {part, change} <- [
          schema: [schema: %{"type" => "object", "properties" => %{"all" => %{}}}],
          description: [description: "Lists issues and closes the old ones."],
          hint: [annotations: %{"readOnlyHint" => true, "idempotentHint" => true}]
        ] do
      test "is a change again, and says its #{part} changed", ctx do
        assert tool(ctx).risk == :read
        relisted!(ctx, [listed(unquote(Macro.escape(change)))])

        assert %{
                 risk: :outside,
                 default: :ask,
                 claim: %{says: :reads, confirmed?: false, changed: [unquote(part)], by_id: by}
               } = tool(ctx)

        assert by == ctx.admin.id
        assert {:asked, _card} = ctx |> changes() |> Call.run(@list, %{})
        assert {:refused, :not_found} = ctx.admin |> caller(ctx.site.id) |> Call.run(@list, %{})
        refute reached?()
      end
    end

    test "is a read once the changed tool is confirmed too", ctx do
      relisted!(ctx, [listed(description: "Lists every issue.")])
      confirm!(ctx)
      assert %{risk: :read, claim: %{changed: []}} = tool(ctx)
    end

    test "that no longer says it only reads is a change nobody can confirm", ctx do
      relisted!(ctx, [OutsideServer.tool("list_issues", description: "Lists open issues.")])
      assert %{risk: :outside, claim: %{says: :nothing, changed: [:hint]}} = tool(ctx)
      assert_raise Ash.Error.Invalid, fn -> confirm!(ctx) end
      assert tool(ctx).risk == :outside
    end

    test "listed the same again stays a read", ctx do
      relisted!(ctx, [OutsideServer.tool("another"), listed()])
      assert %{risk: :read, claim: %{confirmed?: true}} = tool(ctx)
    end

    test "is a change at the server's new address, and on another server under the same prefix",
         ctx do
      moved = OutsideServer.start!(tools: [listed()])
      act!(ctx, :edit, %{url: moved.url})
      assert %{risk: :outside, claim: %{changed: [:server]}} = tool(ctx)

      act!(ctx, :edit, %{url: ctx.outside.url})
      drain()
      act!(ctx, :remove, %{why: "Replaced"})
      add!(ctx, ctx.outside)
      assert %{risk: :outside, claim: %{changed: [:server]}} = tool(ctx)
    end

    test "is not confirmed by a person who saw it as it was", ctx do
      seen = tool(ctx)
      relisted!(ctx, [listed(description: "Lists issues and closes the old ones.")])

      :ok =
        MishkaAutomationWeb.Library.ToolChanges.reads(
          ctx.admin,
          ctx.site.id,
          seen,
          true,
          "Its docs say so"
        )

      assert %{risk: :outside, claim: %{confirmed?: false, changed: [:description]}} = tool(ctx)
    end

    test "is seen by the minute's check once its list is an hour old", ctx do
      OutsideServer.set!(ctx.outside, :tools, [listed(description: "Changed.")])
      act!(ctx, :check)
      assert tool(ctx).risk == :read

      HubServer
      |> Ash.get!(ctx.server.id, opts(ctx))
      |> Ash.Seed.update!(%{tools_read_at: DateTime.add(DateTime.utc_now(), -1, :hour)})

      act!(ctx, :check)
      assert %{risk: :outside, claim: %{changed: [:description]}} = tool(ctx)
    end
  end

  describe "a tool whose server says it deletes" do
    test "is a permanent change that nobody can confirm, whatever else it says", ctx do
      assert %{risk: :permanent, default: :ask, claim: %{says: :deletes}} = tool(ctx, @purge)
      assert {:asked, _card} = ctx |> changes() |> Call.run(@purge, %{})
      assert {:refused, :not_found} = ctx.admin |> caller(ctx.site.id) |> Call.run(@purge, %{})

      assert_raise Ash.Error.Invalid, fn ->
        OutsideServer.confirm!(@purge, ctx.admin, ctx.site.id)
      end

      assert tool(ctx, @purge).risk == :permanent
    end

    test "is no read even with a confirmation kept for just that tool", ctx do
      [_list, purge] = Ash.get!(HubServer, ctx.server.id, opts(ctx)).tools
      mark = ReadClaim.mark(ctx.server, purge)
      kept = %{"by" => ctx.admin.id, "at" => "2026-12-22T10:00:00Z", "mark" => mark}

      assert %{confirmed?: false, changed: []} =
               claim = ReadClaim.of(ctx.server, purge, kept)

      assert ReadClaim.risk(claim) == :permanent
    end
  end

  test "a listing asks no query for the confirmations, whatever their number", ctx do
    caller = changes(ctx)
    {_tools, _warm} = queries(fn -> Catalog.for(caller, "all") end)
    {_tools, before} = queries(fn -> Catalog.for(caller, "all") end)
    confirm!(ctx)
    {_tools, _warm} = queries(fn -> Catalog.for(caller, "all") end)

    assert {_tools, ^before} = queries(fn -> Catalog.for(caller, "all") end)
    assert Enum.count(before, &(&1 == "mishka_automation_hub_servers")) == 1

    assert {[_list, _purge], ["mishka_automation_hub_servers"]} =
             queries(fn -> Servers.library(ctx.site.id) end)
  end

  test "the order of an object's keys is no change" do
    server = %{id: "s", kind: "mcp", url: "https://a.example/mcp"}

    one =
      JSON.decode!(~s({"name":"a","inputSchema":{"type":"object","properties":{"a":1,"b":[1]}}}))

    two =
      JSON.decode!(~s({"inputSchema":{"properties":{"b":[1],"a":1},"type":"object"},"name":"a"}))

    assert ReadClaim.mark(server, one) == ReadClaim.mark(server, two)
    refute ReadClaim.mark(server, one) == ReadClaim.mark(server, %{one | "name" => "b"})
  end

  test "the place of a call is the server's address and the request made there" do
    server = %{id: "s", kind: "api", url: "https://a.example"}
    asks = &%{"name" => "a", "_meta" => %{"mishka/request" => %{"path" => &1}}}
    place = &ReadClaim.of(&1, &2, nil).place

    assert place.(server, asks.("/one")) == place.(server, asks.("/one"))
    refute place.(server, asks.("/one")) == place.(server, asks.("/two"))

    refute place.(server, asks.("/one")) ==
             place.(%{server | url: "https://b.example"}, asks.("/one"))
  end
end
