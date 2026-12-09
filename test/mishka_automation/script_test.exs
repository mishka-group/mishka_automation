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

defmodule MishkaAutomation.ScriptTest do
  @moduledoc """
  The Lua sandbox (#94): the sandbox refuses the OS, the time and the memory limits stop a script
  (seen from the process's end and the telemetry, never a sleep), a script reads only its own
  site's records through the actions it may call, a site may turn Lua off, and the script reads
  the run's data and logs lines.
  """
  # The telemetry handlers and a site's settings are read by every test.
  use MishkaAutomation.Test.Case, async: false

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
             MishkaAutomation.ScriptTest.Greeter
           ]

    assert {:ok, %{result: "hello Ada"}} =
             Script.run(~s|return greeter.hello("Ada")|, site_id: site_id)

    package = to_string(Application.get_application(MishkaAutomation.ScriptTest.Greeter))

    MishkaCmsCore.Settings.put(Installed.off_key(), %{package => true}, site_id: site_id)

    assert Script.api_modules(site_id) == [MishkaAutomation.Script.Api]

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
