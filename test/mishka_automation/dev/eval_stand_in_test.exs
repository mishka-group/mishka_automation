# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.EvalStandInTest do
  @moduledoc """
  The sample eval suites of a development site (#329): each state of a run without a model or a key,
  made once, by nobody on a site by itself, and not there in a production build.
  """

  # The build a node says it is, is the node's own.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  import MishkaAutomation.Test.Evals

  alias MishkaAutomation.Dev.{EvalSamples, EvalStandIn}
  alias MishkaAutomation.Evals.Provide
  alias MishkaAutomation.{EvalSuite, Plugins, Scope}
  alias MishkaAutomationWeb.Evals.Words

  setup :automation_site

  setup do
    %{master: create_user_with_permissions!(["admin:dashboard:*"])}
  end

  defp made(site) do
    EvalSuite
    |> Ash.Query.filter(kind == :made)
    |> Ash.Query.sort(name: :asc)
    |> Ash.read!(tenant: site.id, authorize?: false)
  end

  test "the three suites show a run that passes, one below its bar and one that cannot finish",
       ctx do
    :ok = EvalSamples.stand_ins(ctx.site.id, ctx.master)
    :ok = EvalSamples.stand_ins(ctx.site.id, ctx.master)
    assert [cannot, right, wrong] = made(ctx.site)
    assert Enum.all?([cannot, right, wrong], &(&1.asked_at != nil and &1.runs_on == :hand))
    drain!()

    assert %{state: :done, passed: true, cases: 12, passing: 12} = last_run(right)

    assert %{state: :done, passed: false, passing: 5, no_result: 1, worse: 0} = last_run(wrong)

    assert %{state: :failed, failure: why, cases: 4, results: tried} = run = last_run(cannot)
    assert why =~ "stopped answering"

    assert run |> Words.tried(tried) |> unmarked() ==
             "It tried 2 of its 4 cases before it ended: 2 of 2 pass."

    assert Enum.all?(examples(right), &(Words.origin(&1) == "A sample"))

    {:ok, _asked} = Scope.update(wrong, :ask, ctx.master)
    drain!()
    run = last_run(wrong)
    assert %{state: :done, passing: 4, worse: 1} = run
    assert_example(run, "Languages", state: :fail, change: :broke)
  end

  test "no site has a suite of it by itself, and a production build does not have it", ctx do
    assert EvalStandIn in Plugins.all(:eval_subjects)
    _made = Provide.missing(ctx.site.id)

    refute "samples.stand_in" in (EvalSuite
                                  |> Ash.read!(tenant: ctx.site.id, authorize?: false)
                                  |> Enum.map(& &1.subject))

    Application.put_env(:mishka_cms_core, :env_test?, false)
    on_exit(fn -> Application.put_env(:mishka_cms_core, :env_test?, true) end)

    assert {:reply, %{modules: []}} = EvalStandIn.Subjects.call(%{modules: []})
    assert {:reply, %{modules: []}} = EvalStandIn.Checks.call(%{modules: []})
  end
end
