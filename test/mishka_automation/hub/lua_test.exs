# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.LuaTest do
  @moduledoc """
  The hub's code mode (#184): one Lua script calls several tools in one round trip, each call
  through the same door as `call_tool` (its limit, the catalogue, Never, Ask first, the caller's
  site, one log row), in the sandbox every Automation script runs in. Written with the kit an
  extension's suite uses (`MishkaAutomation.Test.HubLua`).
  """
  # The test's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua

  alias MishkaAutomation.Hub.{Call, Error, Lua}
  alias MishkaAutomation.{HubCall, Project, Scope, Script}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings

  @area "admin:dashboard:automation:project"

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    staff =
      create_user_with_permissions!([@area, "admin:dashboard:automation:decision"],
        site_id: site.id
      )

    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{site: site, staff: staff, admin: admin}
  end

  defp writer(ctx, opts \\ []),
    do: caller(ctx.staff, ctx.site.id, Keyword.merge([group: "all", read_only: false], opts))

  defp project!(ctx, name, site \\ nil) do
    site = site || ctx.site

    owner =
      case site == ctx.site do
        true -> ctx.staff
        false -> create_user_with_permissions!([@area], site_id: site.id)
      end

    create_project!([name: name], actor: owner, tenant: site.id)
  end

  defp projects(ctx), do: Ash.read!(Project, authorize?: false, tenant: ctx.site.id)

  defp rows(ctx),
    do:
      HubCall
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)

  defp policy(ctx, name, policy),
    do: {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name), policy)

  test "a script calls two read tools and returns both, one span and one log row each", ctx do
    project!(ctx, "First")
    ref = watch_telemetry([Lua.event() ++ [:stop], Call.event() ++ [:stop]])

    answer =
      lua_eval(writer(ctx), ~S"""
      local all = hub.call("hub_test:project:read", {})
      local mine = hub.call("hub_test.my_projects")
      print("read " .. #all.records)
      return { all = #all.records, mine = mine.records[1].name }
      """)

    assert %{"status" => "ok", "result" => %{"all" => 1, "mine" => "First"}, "log" => [_line]} =
             answer

    assert ran(answer) == ["hub_test:project:read", "hub_test.my_projects"]

    assert ctx |> rows() |> Enum.map(&{&1.tool, &1.outcome}) == [
             {"hub_test:project:read", :ok},
             {"hub_test.my_projects", :ok},
             {"lua_eval", :ok}
           ]

    assert [read, mine, script] = rows(ctx)
    assert read.script_id == script.script_id and mine.script_id == script.script_id
    assert {nil, nil} == {read.script, mine.script}
    assert HubCall.script_text(script) =~ ~s(hub.call("hub_test.my_projects"\))

    for tool <- ["hub_test:project:read", "hub_test.my_projects"],
        do:
          assert_receive({[:mishka_cms, :automation_hub, :call, :stop], ^ref, _, %{tool: ^tool}})

    assert_receive {[:mishka_cms, :automation_hub, :lua, :stop], ^ref, %{duration: _},
                    %{outcome: :ok, calls: 2}}
  end

  test "the log keeps a script sealed, with no key or address in it, and sends it to no one",
       ctx do
    key = "sk_" <> "live_" <> String.duplicate("a1B2", 8)

    :ok =
      Application.fetch_env!(:mishka_cms_core, :endpoint).subscribe(
        "automation:#{ctx.site.id}:hub"
      )

    lua_eval(
      writer(ctx),
      ~s(local k = "#{key}"\nlocal who = "ana@shop.co"\nlocal tel = "+1 555 010 9999"\nreturn 1)
    )

    assert [%{script: sealed} = row] = rows(ctx)
    refute sealed =~ "local"
    text = HubCall.script_text(row)
    assert text =~ "return 1"
    refute text =~ key or text =~ "ana@shop.co"
    assert text =~ ~s(local tel = "+1 555 010 0100")

    assert_receive %{payload: %{data: %HubCall{tool: "lua_eval", script: nil}}}
  end

  test "a tool outside the caller's group, a write of a read-only key and a Never tool are refused, nothing written",
       ctx do
    policy(ctx, "hub_test:project:update", :never)
    project = project!(ctx, "Kept")

    script = ~s"""
    local _, a = hub.call("hub_test:project:create", {input = {name = "Outside"}})
    local _, b = hub.call("hub_test:project:update", {id = "#{project.id}", input = {name = "Changed"}})
    return { a = a and a.errors[1].code, b = b and b.errors[1].code }
    """

    content = lua_eval(writer(ctx, group: "content"), script)
    assert %{"status" => "ok", "result" => %{"a" => "not_found"}} = content
    assert_refused(content, "hub_test:project:create", "not_found")

    read_only = lua_eval(writer(ctx, read_only: true), script)
    assert_refused(read_only, "hub_test:project:create", "not_found")
    assert_refused(read_only, "hub_test:project:update")

    never = lua_eval(writer(ctx), script)
    assert_refused(never, "hub_test:project:update")
    assert ran(never) == ["hub_test:project:create"]

    assert ctx |> projects() |> Enum.map(& &1.name) |> Enum.sort() == ["Kept", "Outside"]
  end

  describe "ask first" do
    setup ctx do
      policy(ctx, "hub_test:project:create", :ask)
      :ok
    end

    test "stops the script at the tool with the call to look at; what came before ran, nothing after",
         ctx do
      answer =
        lua_eval(writer(ctx), ~S"""
        hub.call("hub_test:project:read", {})
        local ok = pcall(hub.call, "hub_test:project:create", {input = {name = "Asked"}})
        hub.call("hub_test:project:read", {})
        return "carried on"
        """)

      assert %{"status" => "asked", "call" => call_id, "card" => card_id, "message" => _one} =
               answer

      assert [%{"status" => "ok"}, %{"status" => "asked", "tool" => "hub_test:project:create"}] =
               answer["calls"]

      assert projects(ctx) == []

      card = Ash.get!(MishkaAutomation.Wait, card_id, authorize?: false, tenant: ctx.site.id)
      {:ok, _} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.staff)

      assert {:ok, %{"name" => "Asked"}} = Call.status(writer(ctx), call_id)
      assert [%{name: "Asked"}] = projects(ctx)
    end

    test "lua_docs lists only the tools a script may call without asking", ctx do
      policy(ctx, "hub_test:project:update", :never)

      assert %{"status" => "ok", "guide" => guide} = lua_docs(writer(ctx))
      assert guide =~ "hub.call"

      assert %{"tools" => tools} = lua_docs(writer(ctx), "cms.hub_test.project")
      names = Enum.map(tools, & &1["name"])

      assert "hub_test:project:read" in names
      refute "hub_test:project:create" in names
      refute "hub_test:project:update" in names

      assert %{"status" => "ok", "arguments" => %{}} =
               lua_docs(writer(ctx), "hub_test:project:read")

      assert %{"errors" => [%{"code" => "not_found"}]} =
               lua_docs(writer(ctx), "hub_test:project:create")
    end
  end

  test "another site's records are out of reach", ctx do
    policy(ctx, "hub_test:project:update", :alone)
    theirs = project!(ctx, "Theirs", create_site!())

    answer =
      lua_eval(writer(ctx), ~s"""
      local read = hub.call("hub_test:project:read", {})
      local _, err = hub.call("hub_test:project:update", {id = "#{theirs.id}", input = {name = "Mine now"}})
      return { count = #read.records, err = err.errors[1].code }
      """)

    assert %{"status" => "ok", "result" => %{"count" => 0, "err" => "not_found"}} = answer

    assert %{name: "Theirs"} =
             Ash.get!(Project, theirs.id, authorize?: false, tenant: theirs.site_id)
  end

  test "200 inner calls count as 200 against the caller's limit, with the script as one more",
       ctx do
    {:ok, _} = Settings.put("automation.scripts.max_ms", 10_000, site_id: ctx.site.id)
    {:ok, _} = Settings.put("automation.hub.calls_per_minute", 500, site_id: ctx.site.id)
    caller = writer(ctx, calls_a_minute: 201)

    answer =
      lua_eval(caller, ~S"""
      for _ = 1, 200 do hub.call("hub_test:project:read", {}) end
      return true
      """)

    assert %{"status" => "ok"} = answer
    assert length(ran(answer)) == 200
    assert {:refused, {:slow_down, _ms}} = Call.run(caller, "hub_test:project:read", %{})
  end

  test "a busy loop and a huge text are stopped by the sandbox's limits, the calls before named",
       ctx do
    {:ok, _} = Settings.put("automation.scripts.max_ms", 200, site_id: ctx.site.id)

    looped =
      lua_eval(writer(ctx), ~S"""
      hub.call("hub_test:project:read", {})
      while true do end
      """)

    assert %{"errors" => [%{"code" => "time"}]} = looped
    assert ran(looped) == ["hub_test:project:read"]

    # What the call answered before the stop is handed on, said to be cut.
    assert %{"cut" => true, "partial" => [%{"tool" => "hub_test:project:read", "result" => _}]} =
             looped

    assert %{"errors" => [%{"message" => message}]} = looped
    assert message =~ "The script did not finish"

    huge = lua_eval(writer(ctx), ~S"return string.rep('x', 64 * 1024 * 1024)")
    assert %{"errors" => [%{"code" => "memory"}]} = huge
    refute Map.has_key?(huge, "partial")

    assert [%{tool: "lua_eval", outcome: :failed, answer: %{"reason" => "time"}} | _] =
             ctx |> rows() |> Enum.filter(&(&1.tool == "lua_eval"))
  end

  test "a call that waits longer than the script's own time limit does not end the script",
       ctx do
    :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubSlowTools)
    {:ok, _} = Settings.put("automation.scripts.max_ms", 200, site_id: ctx.site.id)

    waiter =
      Task.async(fn ->
        assert_receive {:marked, call}
        Process.send_after(call, :go, 400)
      end)

    MishkaAutomation.Test.HubSlow.waiter(waiter.pid)

    assert %{"status" => "ok", "result" => "went on", "calls" => [%{"status" => "ok"}]} =
             lua_eval(writer(ctx), ~S"""
             assert(hub.call("hub_test.slow_mark", { name = "slow" }))
             return "went on"
             """)

    Task.await(waiter)
  end

  test "every refusal of the door has its word in a script's calls and its sentence" do
    {:ok, types} = Code.Typespec.fetch_types(Call)

    [members] =
      for {:type, {:refusal, {:type, _line, :union, members}, []}} <- types, do: members

    for member <- members do
      refusal =
        case member do
          {:atom, _line, name} ->
            name

          {:type, _line, :tuple, [{:atom, _, :slow_down}, _ms]} ->
            {:slow_down, 2_000}

          {:type, _line, :tuple, [{:atom, _, name}, _sentence]} ->
            {name, "Why not."}

          {:type, _line, :tuple, [{:atom, _, name}, _s, _table]} ->
            {name, "Why not.", Error.invalid("value", "Why not.", ["name"])}
        end

      name = if is_tuple(refusal), do: elem(refusal, 0), else: refusal
      assert Error.code(refusal) == to_string(name)
      assert {:refused, refusal} |> Error.of() |> Error.sentence_of() =~ ~r/\w/
    end
  end

  test "a change that may not be asked any more is refused in the script, not a crash", ctx do
    policy(ctx, "hub_test:project:create", :ask)
    {:ok, _} = Settings.put("automation.hub.waiting_per_key", 1, site_id: ctx.site.id)

    code = ~S"""
    local made, why = hub.call("hub_test:project:create", {input = {name = "Two"}})
    return { made = made ~= nil, code = why.errors[1].code }
    """

    assert {:asked, _} =
             Call.run(writer(ctx), "hub_test:project:create", %{"input" => %{"name" => "One"}})

    answer = lua_eval(writer(ctx), code)

    assert %{"status" => "ok", "result" => %{"made" => false, "code" => "too_many_waiting"}} =
             answer

    assert_refused(answer, "hub_test:project:create", "too_many_waiting")
  end

  test "a call whose tool wrote before the script's time ran out still leaves its log row",
       ctx do
    :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubSlowTools)
    MishkaAutomation.Test.HubSlow.waiter(self())
    before = Application.get_env(:mishka_automation, Script, [])
    Application.put_env(:mishka_automation, Script, Keyword.put(before, :wait_ms, 200))
    on_exit(fn -> Application.put_env(:mishka_automation, Script, before) end)
    ref = watch_telemetry([Call.event() ++ [:stop]])

    stopped =
      lua_eval(writer(ctx), ~S"""
      hub.call("hub_test.slow_mark", { name = "kept" })
      """)

    assert %{"errors" => [%{"code" => "time"}]} = stopped
    assert_receive {:marked, call}
    send(call, :go)

    assert_receive {[:mishka_cms, :automation_hub, :call, :stop], ^ref, _measurements,
                    %{tool: "hub_test.slow_mark"}}

    assert [%{outcome: :ok}] = ctx |> rows() |> Enum.filter(&(&1.tool == "hub_test.slow_mark"))
    assert "kept" in Enum.map(Ash.read!(MishkaAutomation.Test.HubSlow.Mark), & &1.name)
  end

  test "no os, io, load or require, and no Automation action outside the door", ctx do
    for code <- [
          "return os.execute('ls')",
          "return io.open('/etc/passwd')",
          "return require('os')",
          "return load('return 1')()"
        ] do
      assert %{"errors" => [%{"code" => "script"}], "calls" => []} =
               lua_eval(writer(ctx), code)
    end

    assert %{"status" => "ok", "result" => true} =
             lua_eval(writer(ctx), "return automation == nil and input == nil")
  end

  test "a site with Lua off refuses the script and runs nothing", ctx do
    {:ok, _} = Settings.put(Script.enabled_key(), false, site_id: ctx.site.id)

    assert %{"errors" => [%{"code" => "off"}]} =
             lua_eval(
               writer(ctx),
               ~S"return hub.call('hub_test:project:create', {input = {name = 'x'}})"
             )

    assert projects(ctx) == []
  end
end
