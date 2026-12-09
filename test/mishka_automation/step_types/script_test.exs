# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.ScriptTest do
  @moduledoc """
  "Run a Lua script" (#94) through the engine: a script hands its result to the next step, a
  failing one takes the failure path, a site with Lua off fails it with its sentence, a group
  done by a Lua expression goes on or fails, and only a person with the script permission writes
  or changes Lua in a workflow.
  """
  # The job queue and a site's settings are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.JoinRule.Script, as: ScriptRule
  alias MishkaAutomation.{Run, Script}

  setup :automation_site

  defp script(id, group, code),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "script.lua",
      "name" => "Script #{id}",
      "settings" => %{"code" => code},
      "retry" => %{"max_attempts" => 1}
    }

  defp delay(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "delay",
      "name" => "Then #{id}",
      "settings" => %{"seconds" => 1}
    }

  defp draft(groups, steps, pipes \\ []),
    do: %{
      "meta" => %{"name" => "Scripts"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes
    }

  defp run!(ctx, draft, input \\ %{}) do
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp output(run, step), do: run.data["steps"][step]

  describe "a script step in a run" do
    test "reads its own site's rows as the person who started the run, never another site's",
         ctx do
      other = automation_site(%{})
      steps = [script("s", "g", "return 1")]

      theirs =
        published_workflow!(
          %{project_id: other.project.id, draft: draft([%{"key" => "g", "name" => "g"}], steps)},
          opts(other)
        )

      their_run = start_run!(%{workflow_id: theirs.id}, opts(other))

      code = """
      local runs = assert(automation.runs.list({ fields = { "id" } }))
      local ids = {}
      for _, run in ipairs(runs) do ids[#ids + 1] = run.id end
      return ids
      """

      run = run!(ctx, draft([%{"key" => "g", "name" => "g"}], [script("list", "g", code)]))

      assert run.state == :succeeded
      ids = output(run, "list")["output"]["result"]
      assert run.id in ids
      refute their_run.id in ids
    end

    test "hands what it returns to the next step, which reads it as input", ctx do
      run =
        run!(
          ctx,
          draft([%{"key" => "g", "name" => "g"}], [
            script("double", "g", """
            local n = input().input.n
            log("doubling " .. n)
            return { doubled = n * 2 }
            """),
            script("add", "g", "return input().steps.double.output.result.doubled + 1")
          ]),
          %{"n" => 20}
        )

      assert run.state == :succeeded

      assert %{"outcome" => "ok", "output" => %{"result" => %{"doubled" => 40}, "log" => log}} =
               output(run, "double")

      assert log == ["doubling 20"]
      assert output(run, "add")["output"]["result"] == 41
    end

    test "a failing script takes the failure path with its sentence", ctx do
      groups = [
        %{"key" => "calc", "name" => "Calc"},
        %{"key" => "tell", "name" => "Tell"}
      ]

      pipes = [%{"from" => "calc", "to" => "tell", "kind" => "failure", "on" => "error"}]

      run =
        run!(
          ctx,
          draft(
            groups,
            [script("broken", "calc", "error('no price')"), delay("tell", "tell")],
            pipes
          )
        )

      assert run.current_step_id == "tell"
      assert output(run, "broken")["outcome"] == "error"

      [broken] =
        run |> step_runs(opts(ctx)) |> Enum.filter(&(&1.step_id == "broken" and &1.error))

      assert broken.error =~ "The script failed"
      assert broken.error =~ "no price"
    end

    test "on a site that turned Lua off the step fails and says so", ctx do
      MishkaCmsCore.Settings.put(Script.enabled_key(), false, site_id: ctx.site.id)

      run = run!(ctx, draft([%{"key" => "g", "name" => "g"}], [script("s", "g", "return 1")]))

      assert run.state == :failed
      assert run.error =~ "Lua scripts are turned off on this site"
    end
  end

  describe "a script that would fail the same way again" do
    defp retried(id, code, settings \\ %{}),
      do: %{
        script(id, "g", code)
        | "settings" => Map.put(settings, "code", code),
          "retry" => %{"max_attempts" => 3, "backoff_seconds" => 10}
      }

    defp tries(ctx, run, id),
      do: run |> step_runs(opts(ctx)) |> Enum.count(&(&1.step_id == id))

    defp once!(ctx, step) do
      run = run!(ctx, draft([%{"key" => "g", "name" => "g"}], [step]))
      assert run.state == :failed
      assert tries(ctx, run, step["id"]) == 1
      refute run.error =~ "retryable"
      run
    end

    test "is not tried again when it ran past its time limit", ctx do
      run = once!(ctx, retried("loop", "while true do end", %{"time_limit_ms" => 100}))
      assert run.error =~ "ran past its limit"
    end

    test "is not tried again when it used more than its memory", ctx do
      code = """
      local s = "x"
      while true do s = s .. s end
      """

      run = once!(ctx, retried("grow", code, %{"memory_mb" => 2}))
      assert run.error =~ "MB of memory"
    end

    test "is not tried again when it does not compile", ctx do
      run = once!(ctx, retried("typo", "return (1 +"))
      assert run.error =~ "The script does not compile"
    end

    test "is not tried again on a site that turned Lua off", ctx do
      MishkaCmsCore.Settings.put(Script.enabled_key(), false, site_id: ctx.site.id)

      run = once!(ctx, retried("off", "return 1"))
      assert run.error =~ "Lua scripts are turned off on this site"
    end

    test "an error the script raised is tried again by its retry rule", ctx do
      run = run!(ctx, draft([%{"key" => "g", "name" => "g"}], [retried("raise", "error('x')")]))

      assert run.state == :waiting
      assert tries(ctx, run, "raise") == 1
    end
  end

  describe "a group done by a Lua expression" do
    defp together!(ctx, expression) do
      groups = [
        %{
          "key" => "checks",
          "name" => "Checks",
          "mode" => "together",
          "rules" => %{"join" => "script", "join_options" => %{"expression" => expression}}
        },
        %{"key" => "after", "name" => "After"}
      ]

      steps = [
        script("one", "checks", "return 1"),
        script("two", "checks", "return 2"),
        script("three", "checks", "error('down')"),
        delay("after", "after")
      ]

      run!(ctx, draft(groups, steps, [%{"from" => "checks", "to" => "after"}]))
    end

    test "goes on when the expression says true", ctx do
      run = together!(ctx, "ok >= 2 and total == 3")
      assert run.current_step_id == "after"
      refute run.state == :failed
    end

    test "goes on as soon as it says true, before the other branches end", ctx do
      run = together!(ctx, "ok >= 1 and failed == 0")
      assert run.current_step_id == "after"
    end

    test "fails when every branch ended and it still says false", ctx do
      run = together!(ctx, "ok == total")
      assert run.state == :failed
    end
  end

  describe "the script join rule" do
    @counts %{total: 5, needed: 5, ok: 3, refused: 1, failed: 1, open: 1}

    test "reads the counts and answers true or false" do
      assert ScriptRule.met?(@counts, %{"expression" => "ok >= 3 and failed < 2"})
      refute ScriptRule.met?(@counts, %{"expression" => "ok - refused > 2"})
      assert ScriptRule.met?(@counts, %{"expression" => "open + ok + failed == total"})
      assert ScriptRule.unmet(@counts, %{}) == :failed
    end

    test "is false for what is not one expression, or what does not stay small" do
      for expression <- [
            nil,
            "",
            "ok) end os.exit() (function() return (1",
            "ok --",
            "ok --[[",
            String.duplicate("1 + ", 200) <> "1",
            "(function() while true do end end)()",
            "#string.rep('x', 100000) > 0",
            "os.execute('ls')",
            "ok"
          ] do
        refute ScriptRule.met?(@counts, %{"expression" => expression}), inspect(expression)
      end

      assert :ok = ScriptRule.check("ok >= 1")
      assert {:error, _sentence} = ScriptRule.check("ok >=")
      assert {:error, _sentence} = ScriptRule.check(String.duplicate("1+", 300) <> "1")
    end
  end

  describe "who may write Lua" do
    setup ctx do
      editor =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: editor.id, role: :editor},
        opts(ctx)
      )

      %{editor: editor}
    end

    defp lua_draft(code),
      do:
        draft([%{"key" => "g", "name" => "g"}], [
          script("s", "g", code),
          delay("d", "g")
        ])

    test "a person without the script permission is refused when adding or changing a script",
         ctx do
      workflow =
        create_workflow!(
          %{project_id: ctx.project.id, draft: draft([%{"key" => "g", "name" => "g"}], [])},
          opts(ctx)
        )

      assert {:error, error} =
               MishkaAutomation.save_draft(workflow, lua_draft("return 1"),
                 actor: ctx.editor,
                 tenant: ctx.site.id
               )

      assert Exception.message(error) =~ "script permission"

      assert {:error, _refused} =
               MishkaAutomation.create_workflow(
                 %{project_id: ctx.project.id, draft: lua_draft("return 1")},
                 actor: ctx.editor,
                 tenant: ctx.site.id
               )

      written = MishkaAutomation.save_draft!(workflow, lua_draft("return 1"), opts(ctx))

      assert {:error, _refused} =
               MishkaAutomation.save_draft(written, lua_draft("return 2"),
                 actor: ctx.editor,
                 tenant: ctx.site.id
               )

      grouped =
        written.draft
        |> put_in(["groups"], [
          %{
            "key" => "g",
            "name" => "g",
            "mode" => "together",
            "rules" => %{"join" => "script", "join_options" => %{"expression" => "ok > 0"}}
          }
        ])

      assert {:error, _refused} =
               MishkaAutomation.save_draft(written, grouped,
                 actor: ctx.editor,
                 tenant: ctx.site.id
               )
    end

    test "the same person edits the rest of a workflow that holds a script", ctx do
      workflow =
        create_workflow!(%{project_id: ctx.project.id, draft: lua_draft("return 1")}, opts(ctx))

      renamed = put_in(workflow.draft, ["meta", "name"], "Renamed")

      assert {:ok, saved} =
               MishkaAutomation.save_draft(workflow, renamed,
                 actor: ctx.editor,
                 tenant: ctx.site.id
               )

      assert saved.draft["meta"]["name"] == "Renamed"

      removed = %{renamed | "steps" => Enum.reject(renamed["steps"], &(&1["id"] == "s"))}

      assert {:ok, _saved} =
               MishkaAutomation.save_draft(saved, removed,
                 actor: ctx.editor,
                 tenant: ctx.site.id
               )
    end

    test "a person with the script permission writes one", ctx do
      writer =
        create_user_with_permissions!(
          ["admin:dashboard:automation:workflow", "admin:dashboard:automation:script"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: writer.id, role: :editor},
        opts(ctx)
      )

      workflow =
        create_workflow!(
          %{project_id: ctx.project.id, draft: draft([%{"key" => "g", "name" => "g"}], [])},
          opts(ctx)
        )

      assert {:ok, _saved} =
               MishkaAutomation.save_draft(workflow, lua_draft("return 1"),
                 actor: writer,
                 tenant: ctx.site.id
               )
    end
  end
end
