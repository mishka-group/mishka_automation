# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.TerminalTest do
  @moduledoc "Suites run from a terminal (`mix automation.eval`): which ones a name takes, and what each gave."
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureIO
  import MishkaAutomation.Test.Evals

  alias MishkaAutomation.Evals.Terminal
  alias MishkaAutomation.Test.ProbeEvals
  alias Mix.Tasks.Automation.Eval

  doctest MishkaAutomation.Evals.Terminal

  setup :automation_site

  setup ctx do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
    without_shipped!()
    suite = suite!(ctx.site, "probe.search")
    example!(suite, "Good", input: %{"good" => true}, expect: ["probe.says"])
    Map.put(ctx, :suite, suite)
  end

  # The run is a job, so it is worked off once it is asked, as the host's queue does.
  defp run(ctx, names),
    do: Terminal.run(names, site: ctx.site.id, actor: ctx.admin, asked: fn _suite -> drain!() end)

  test "a suite is named by what it tests, its name or its id, and passes", ctx do
    for name <- ["probe.search", ctx.suite.name, ctx.suite.id] do
      assert {:ok, [%{passed: true, passing: 1, cases: 1, error: nil, failed: []}]} =
               run(ctx, [name])
    end
  end

  test "one that does not pass says which case, and one that cannot run says why", ctx do
    example!(ctx.suite, "Bad", input: %{"good" => false}, expect: ["probe.says"])

    assert {:ok, [%{passed: false, passing: 1, cases: 2, failed: ["Bad"]}]} =
             run(ctx, ["probe.search"])

    for kase <- examples(ctx.suite), do: Ash.destroy!(kase, action: :remove, authorize?: false)
    assert {:ok, [%{passed: false, error: why}]} = run(ctx, ["probe.search"])
    assert why == "It has no case to run."
  end

  test "a name nobody has is said, with no run", ctx do
    assert {:error, said} = run(ctx, ["probe.search", "no_such_plugin"])
    assert said =~ "no_such_plugin"
  end

  test "the task ends with an error when a suite did not pass", ctx do
    create_user_with_permissions!(["*"])
    args = ["--suite", "no_such_plugin", "--site", ctx.site.id]
    assert_raise Mix.Error, ~r/no_such_plugin/, fn -> capture_io(fn -> Eval.run(args) end) end
  end
end
