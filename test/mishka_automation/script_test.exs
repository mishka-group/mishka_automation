# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ScriptTest.Greeter do
  @moduledoc false
  use Lua.API, scope: "greeter"

  deflua(hello(name), do: "hello " <> name)
end

defmodule MishkaAutomation.ScriptTest.AddsApi do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.ScriptTest.Greeter, String]}}
end

defmodule MishkaAutomation.ScriptTest.Maker do
  @moduledoc false
  use Lua.API, scope: "maker"

  alias MishkaAutomation.Script

  deflua project(name), lua do
    %{input: %{"actor" => actor, "site_id" => site_id}} = Script.given(lua)

    project =
      MishkaAutomation.create_project!(%{name: name},
        actor: actor,
        tenant: site_id,
        context: %{warn_on_transaction_hooks?: false}
      )

    project.id
  end

  deflua trying(), lua do
    Script.given(lua).try?
  end
end

defmodule MishkaAutomation.ScriptTest.AddsMaker do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.ScriptTest.Maker]}}
end

defmodule MishkaAutomation.ScriptTest.Waiter do
  @moduledoc false
  use Lua.API, scope: "waiter"

  alias MishkaAutomation.Script

  # A host call that waits on something outside the script, as Knowledge's search waits on its
  # provider: the wait itself is what the tests measure, so it is a real one.
  deflua wait(ms) do
    fn ->
      Process.sleep(trunc(ms))
      "waited"
    end
    |> Script.uncounted("waiter.wait")
  end
end

defmodule MishkaAutomation.ScriptTest do
  @moduledoc """
  The Lua sandbox (#94): the sandbox refuses the OS, the time and the memory limits stop a script
  (seen from the process's end and the telemetry, never a sleep), a script reads only its own
  site's records through the actions it may call, a site may turn Lua off, and the script reads
  the run's data and logs lines.
  """
  # The telemetry handlers and a site's settings are read by every test.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]

  alias MishkaAutomation.Script
  alias MishkaAutomation.Settings.{Defaults, Installed}

  @failed [:mishka_cms, :automation_script, :failed]
  @stop [:mishka_cms, :automation_script, :stop]

  setup :automation_site

  test "the sandbox refuses os.execute, io and require", ctx do
    for code <- ["return os.execute('ls')", "return io.open('/etc/passwd')", "require('os')"] do
      assert {:error, %{reason: :script, message: message}} =
               Script.run(code, site_id: ctx.site.id, actor: ctx.admin)

      assert message =~ "The script failed"
    end
  end

  test "a script that returns a second value is told it returns one, and collectgarbage answers",
       ctx do
    for code <- ["return collectgarbage('count')", "return 1, 2"] do
      assert {:error, %{reason: :script, message: message}} =
               Script.run(code, site_id: ctx.site.id, actor: ctx.admin)

      assert message =~ "returned more than one value"
      assert message =~ "Return one value"
    end

    assert {:ok, %{result: kb}} =
             Script.run("local kb = collectgarbage('count') return kb", site_id: ctx.site.id)

    assert is_number(kb)

    assert {:error, %{message: "The script failed: " <> _said}} =
             Script.run("return nil, 'oops'", site_id: ctx.site.id)
  end

  doctest MishkaAutomation.Script

  describe "typed_keys/1" do
    test "names the lines of a text under a secret's name, or with a key's own shape" do
      code = """
      local password = "hunter2"
      local headers = { ["Authorization"] = "Bearer abcdef" }
      local note = [[sk_test_typed_here_1]]
      log("Bearer abcdefghijklmnopqrst")
      """

      assert Script.typed_keys(code) == [1, 2, 3, 4]
    end

    test "leaves what is read, compared, empty, a sentence or a count" do
      code = """
      local token = input().token
      local same = settings()["api_key"] == "x"
      local secret = ""
      local password = "Ask the desk for it"
      local max_tokens = 200
      local passed = "yes"
      local plan = "Basic plan for small shops"
      """

      assert Script.typed_keys(code) == []
    end

    test "reads code that does not parse" do
      assert Script.typed_keys("local api_key = 'abc123'\nif then") == [1]
    end
  end

  describe "refused_calls/2" do
    @callable ["log", "input", "automation.runs.list"]

    test "finds the calls the lua sandbox refuses, with their lines, and leaves the ones it runs" do
      code = """
      local data = input()
      local when = os.time() + os.clock()
      local f = function()
        return io.open('/etc/passwd')
      end
      require 'socket'
      local day = os.date('%d')
      load('return 1')()
      return os.execute('ls')
      """

      assert {:ok, refused} = Script.refused_calls(code, @callable)

      assert Enum.map(refused, &{&1.call, &1.line, &1.kind}) == [
               {"io.open", 4, :sandbox},
               {"require", 6, :sandbox},
               {"load", 8, :sandbox},
               {"os.execute", 9, :sandbox}
             ]
    end

    test "the refused names are read from the lua dep's own sandbox" do
      sandboxed = Script.sandboxed()

      for name <- ~w(os.execute os.exit os.getenv io require load loadfile dofile package),
          do: assert(MapSet.member?(sandboxed, name), name)

      for name <- ~w(os os.time os.clock os.date string.format print pairs),
          do: refute(MapSet.member?(sandboxed, name), name)
    end

    test "finds an action name a script may not call, and leaves the ones it may and its own" do
      code = """
      local function twice(n) return n * 2 end
      log('start')
      local runs = automation.runs.list({ fields = { "id" } })
      automation.runs['destroy']({ id = 1 })
      automation.workflows:list()
      return twice(#runs)
      """

      assert {:ok, refused} = Script.refused_calls(code, @callable)

      assert Enum.map(refused, &{&1.call, &1.line, &1.kind}) == [
               {"automation.runs.destroy", 4, :action},
               {"automation.workflows.list", 5, :action}
             ]
    end

    test "plain code has nothing to say, and code that does not parse is :error" do
      assert {:ok, []} = Script.refused_calls("return string.upper('ok')", @callable)
      assert :error = Script.refused_calls("return (1 +", @callable)
    end
  end

  test "code that does not compile is told apart from an error the script raised", ctx do
    ref = watch_telemetry([@failed])
    site_id = ctx.site.id

    assert {:error, %{reason: :compile, message: message} = failure} =
             Script.run("return (1 +", site_id: site_id)

    assert message =~ "The script does not compile"
    refute Script.retry?(failure)
    assert_received {@failed, ^ref, _measures, %{site_id: ^site_id, reason: :compile}}

    assert {:error, %{reason: :script} = raised} = Script.run("error('x')", site_id: site_id)
    assert Script.retry?(raised)

    assert {:error, %{reason: :compile, message: hash}} =
             Script.run("return 1 # a note", site_id: site_id)

    assert hash =~ "The script does not compile"
  end

  test "a script's own words reach its run and never the server's log", ctx do
    for code <- [~s|error("Ada owes 12")|, ~s|return nil, "Ada owes 12"|] do
      {answered, log} = with_log(fn -> Script.run(code, site_id: ctx.site.id) end)

      assert {:error, %{reason: :script, message: message}} = answered
      assert message =~ "Ada owes 12"
      assert log =~ "a Lua script"
      refute log =~ "Ada"
    end
  end

  test "the VM is readied once, before any script's clock starts" do
    :persistent_term.erase({Script, :warm})
    assert Script.warm() == :ok
    assert :persistent_term.get({Script, :warm}) == true
    assert Script.warm() == :ok
  end

  test "a script past its time limit is stopped by the clock", ctx do
    ref = watch_telemetry([@failed, @stop])
    site_id = ctx.site.id

    assert {:error, %{reason: :time, limit: :time, message: message}} =
             Script.run("while true do end",
               site_id: site_id,
               time_ms: 100,
               instructions: :infinity
             )

    assert message =~ "100 ms"

    assert_received {@failed, ^ref, %{duration: duration},
                     %{site_id: ^site_id, reason: :time, limit: :time}}

    assert duration > 0
    assert_received {@stop, ^ref, _measures, %{site_id: ^site_id, outcome: :failed, limit: :time}}
  end

  describe "a host call's wait (#252)" do
    setup ctx do
      %{apis: Script.api_modules(ctx.site.id) ++ [MishkaAutomation.ScriptTest.Waiter]}
    end

    test "does not count against the script's time limit, and the log says how long it took",
         ctx do
      ref = watch_telemetry([@stop])
      site_id = ctx.site.id

      assert {:ok, %{result: "waited", log: ["mine", waited]}} =
               Script.run(~S|log("mine") return waiter.wait(400)|,
                 site_id: site_id,
                 apis: ctx.apis,
                 time_ms: 200
               )

      assert waited =~ "waiter.wait waited"
      assert waited =~ "outside the script's time limit"

      assert_received {@stop, ^ref, _measures,
                       %{site_id: ^site_id, outcome: :ok, waited_ms: waited_ms}}

      assert waited_ms >= 350
    end

    test "leaves the clock on for the script's own work: a busy loop after it is still stopped",
         ctx do
      ref = watch_telemetry([@failed])

      assert {:error, %{reason: :time, limit: :time}} =
               Script.run("waiter.wait(300) while true do end",
                 site_id: ctx.site.id,
                 apis: ctx.apis,
                 time_ms: 200,
                 instructions: :infinity
               )

      # Stopped at the script's own 200 ms, which the 300 ms wait did not use up.
      assert_received {@failed, ^ref, %{duration: duration}, %{reason: :time}}
      assert System.convert_time_unit(duration, :native, :millisecond) >= 450
    end

    test "still has an outer bound: a wait past every host call's share stops the script", ctx do
      assert {:error, %{reason: :time, limit: :wait, message: message}} =
               Script.run("return waiter.wait(5000)",
                 site_id: ctx.site.id,
                 apis: ctx.apis,
                 time_ms: 200,
                 wait_ms: 100
               )

      assert message =~ "waiter.wait"
      assert message =~ "100 ms"
    end

    test "nested host calls tell the clock once" do
      test = self()

      Task.start(fn ->
        tag = make_ref()
        Process.put({Script, :clock}, {test, tag})
        answer = Script.uncounted(fn -> Script.uncounted(fn -> :inner end, "inner") end, "outer")
        send(test, {:nested, tag, answer})
      end)

      assert_receive {:nested, tag, :inner}
      assert_received {Script, ^tag, :paused, "outer"}
      assert_received {Script, ^tag, :resumed, "outer"}
      refute_received {Script, ^tag, _event, "inner"}
    end
  end

  test "a busy loop runs out of its instruction budget", ctx do
    assert {:error, %{reason: :time, limit: :instructions}} =
             Script.run("while true do end",
               site_id: ctx.site.id,
               time_ms: 1000,
               instructions: 10_000
             )
  end

  test "a script past its memory limit is killed", ctx do
    ref = watch_telemetry([@failed])
    site_id = ctx.site.id
    MishkaCmsCore.Settings.put(Defaults.setting_keys().script_ms, 10_000, site_id: site_id)

    code = """
    local t = {}
    for i = 1, 50000000 do t[i] = { i, i } end
    return #t
    """

    assert {:error, %{reason: :memory, limit: :memory, message: message}} =
             Script.run(code, site_id: site_id, memory_mb: 2, instructions: :infinity)

    assert message =~ "2 MB"
    assert_received {@failed, ^ref, _measures, %{site_id: ^site_id, reason: :memory}}
  end

  test "a script reads only its own site's runs, whichever site it names", ctx do
    workflow = published_workflow!([project_id: ctx.project.id, draft: wait_draft()], opts(ctx))
    own = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    other = automation_site(%{})

    theirs_workflow =
      published_workflow!([project_id: other.project.id, draft: wait_draft()], opts(other))

    theirs = start_run!(%{workflow_id: theirs_workflow.id}, opts(other))

    code = """
    local runs = assert(automation.runs.list({ fields = { "id" } }))
    local ids = {}
    for _, run in ipairs(runs) do ids[#ids + 1] = run.id end
    return ids
    """

    assert {:ok, %{result: ids}} = Script.run(code, site_id: ctx.site.id, actor: ctx.admin)
    assert own.id in ids
    refute theirs.id in ids

    assert {:ok, %{result: []}} = Script.run(code, site_id: ctx.site.id, actor: other.admin)
    assert {:ok, %{result: []}} = Script.run(code, site_id: other.site.id, actor: ctx.admin)
  end

  test "a step asks for less than its site's limits, never more", ctx do
    site_id = ctx.site.id
    assert Script.limits(site_id, nil, nil) == %{ms: 1000, mb: 16}
    assert Script.limits(site_id, 300, 4) == %{ms: 300, mb: 4}
    assert Script.limits(site_id, 9000, 60) == %{ms: 1000, mb: 16}

    MishkaCmsCore.Settings.put(Defaults.setting_keys().script_ms, 60_000, site_id: site_id)
    MishkaCmsCore.Settings.put(Defaults.setting_keys().script_mb, 512, site_id: site_id)
    assert Script.limits(site_id, nil, nil) == %{ms: 10_000, mb: 64}
  end

  test "another extension adds its functions on automation:script_api, until the site switches it off",
       ctx do
    plug_in(MishkaAutomation.Events.script_api(), MishkaAutomation.ScriptTest.AddsApi)
    site_id = ctx.site.id

    assert Script.api_modules(site_id) == [
             MishkaAutomation.Script.Api,
             MishkaAutomation.Knowledge.ScriptApi,
             MishkaAutomation.ScriptTest.Greeter
           ]

    assert {:ok, %{result: "hello Ada"}} =
             Script.run(~s|return greeter.hello("Ada")|, site_id: site_id)

    package = to_string(Application.get_application(MishkaAutomation.ScriptTest.Greeter))

    MishkaCmsCore.Settings.put(Installed.off_key(), %{package => true}, site_id: site_id)

    assert Script.api_modules(site_id) == [
             MishkaAutomation.Script.Api,
             MishkaAutomation.Knowledge.ScriptApi
           ]

    assert {:error, %{reason: :script}} =
             Script.run(~s|return greeter.hello("Ada")|, site_id: site_id)
  end

  test "a site that turned Lua off runs no script", ctx do
    MishkaCmsCore.Settings.put(Script.enabled_key(), false, site_id: ctx.site.id)

    assert {:error, %{reason: :off, message: message}} =
             Script.run("return 1", site_id: ctx.site.id)

    assert message =~ "turned off"
    assert {:ok, %{result: 1}} = Script.run("return 1", site_id: create_site!().id)
  end

  test "a script reads the run's data and its settings, and logs lines", ctx do
    code = """
    local data = input()
    data.input.name = "changed"
    log("hello " .. input().input.name)
    print("printed")
    return { name = input().input.name, limit = settings().time_limit_ms }
    """

    assert {:ok, %{result: result, log: log}} =
             Script.run(code,
               site_id: ctx.site.id,
               input: %{"input" => %{"name" => "Ada"}},
               settings: %{"time_limit_ms" => 500}
             )

    assert result == %{"name" => "Ada", "limit" => 500}
    assert log == ["hello Ada", "printed"]
  end

  describe "a Test run" do
    @tried [:mishka_cms, :automation_script, :tried]
    @start [:mishka_cms, :automation_script, :start]

    test "answers what the script returns on the sample input, and says so", ctx do
      ref = watch_telemetry([@tried])
      site_id = ctx.site.id

      assert {:ok, %{result: %{"hello" => "Ada"}, log: ["got Ada"]}} =
               Script.test_run(
                 ~s|local n = input().input.name\nlog("got " .. n)\nreturn { hello = n }|,
                 site_id: site_id,
                 actor: ctx.admin,
                 input: %{"input" => %{"name" => "Ada"}},
                 workflow_id: "w",
                 step_id: "lua"
               )

      assert_received {@tried, ^ref, %{duration: duration},
                       %{
                         site_id: ^site_id,
                         workflow_id: "w",
                         step_id: "lua",
                         outcome: :ok,
                         reason: nil
                       }}

      assert duration > 0
    end

    test "shows a compile error in plain words", ctx do
      ref = watch_telemetry([@tried])

      assert {:error, %{reason: :compile, message: message}} =
               Script.test_run("return (1 +", site_id: ctx.site.id, actor: ctx.admin)

      assert message =~ "The script does not compile"
      assert_received {@tried, ^ref, _measures, %{outcome: :failed, reason: :compile}}
    end

    test "stops at the step's time limit", ctx do
      assert {:error, %{reason: :time, message: message}} =
               Script.test_run("while true do end",
                 site_id: ctx.site.id,
                 actor: ctx.admin,
                 time_ms: 100
               )

      assert message =~ "100 ms"
    end

    test "refuses a person who may not write Lua, and runs nothing", ctx do
      ref = watch_telemetry([@tried, @start])

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      for actor <- [reader, nil] do
        assert {:error, %{reason: :refused, message: message}} =
                 Script.test_run("return 1", site_id: ctx.site.id, actor: actor)

        assert message =~ "script permission"
        assert_received {@tried, ^ref, _measures, %{outcome: :refused}}
      end

      refute_received {@start, ^ref, _measures, _meta}
    end

    test "keeps nothing a script wrote, where a real run keeps it", ctx do
      plug_in(MishkaAutomation.Events.script_api(), MishkaAutomation.ScriptTest.AddsMaker)
      input = %{"actor" => ctx.admin, "site_id" => ctx.site.id}
      code = ~s|return { id = maker.project("Made by a script"), trying = maker.trying() }|

      assert {:ok, %{result: %{"id" => id, "trying" => true}}} =
               Script.test_run(code, site_id: ctx.site.id, actor: ctx.admin, input: input)

      assert {:error, _not_found} = MishkaAutomation.get_project(id, opts(ctx))

      assert {:ok, %{result: %{"id" => kept, "trying" => false}}} =
               Script.run(code, site_id: ctx.site.id, actor: ctx.admin, input: input)

      assert {:ok, _project} = MishkaAutomation.get_project(kept, opts(ctx))
    end

    test "reads only the person's own site", ctx do
      own = create_workflow!([project_id: ctx.project.id, name: "Ours"], opts(ctx))
      other = automation_site(%{})
      theirs = create_workflow!([project_id: other.project.id, name: "Theirs"], opts(other))

      code = """
      local ids = {}
      for _, w in ipairs(assert(automation.workflows.list({ fields = { "id" } }))) do
        ids[#ids + 1] = w.id
      end
      return ids
      """

      assert {:ok, %{result: ids}} =
               Script.test_run(code, site_id: ctx.site.id, actor: ctx.admin)

      assert own.id in ids
      refute theirs.id in ids

      assert {:ok, %{result: []}} =
               Script.test_run(code, site_id: other.site.id, actor: ctx.admin)
    end
  end

  defp wait_draft,
    do: %{
      "meta" => %{"name" => "Waits"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "g",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 60}
        }
      ]
    }
end
