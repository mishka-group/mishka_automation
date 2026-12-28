# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsWrongTest do
  @moduledoc """
  "This example is wrong" (#335), on the suite "MCP hub", whose run asks no model: a person takes an example a
  plugin ships out of the count with a reason, on the suite's page, and brings it back. It stays in the list, the
  runs leave it out, and it counts again once its source writes it anew. Nobody does it in "Safety", nobody does it
  for another site, and no agent does it at all.

  The page serves `localhost`, so this module runs on its own (`MishkaAutomation.Test.KnowledgePageCase`).
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.ConnCase, only: [settled: 1]
  import MishkaAutomation.Test.Evals

  require Ash.Query
  require Ecto.Query

  alias MishkaAutomation.{EvalCase, Scope}
  alias MishkaAutomation.Evals.{Overview, Shipped}
  alias MishkaAutomation.Hub.{Caller, Catalog}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Install.Extensions

  @wish "The words of a wish find the tool that starts a workflow"
  @why "We start workflows by hand here."

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    %{
      admin: admin,
      suite: shipped!(ctx.site, "automation.hub"),
      conn: log_in(build_conn_for_host(), admin)
    }
  end

  defp shipped!(site, subject) do
    suite = suite!(site, subject)
    :ok = Shipped.in_step(suite)
    suite
  end

  defp kase(suite, name \\ @wish) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id and name == ^name)
    |> Ash.read_one!(tenant: suite.site_id, authorize?: false)
  end

  defp counted(suite),
    do: Ash.load!(suite, [:cases_count], tenant: suite.site_id, authorize?: false).cases_count

  defp mark(kase, actor, why \\ @why),
    do: Scope.update(kase, :mark_wrong, %{wrong_why: why}, actor)

  test "one marked as wrong is in the list and in no run and no number, until it is right", ctx do
    assert %{cases: 12, passing: 12} = run!(ctx.suite)
    before = Overview.numbers(ctx.admin).cases.all

    assert {:ok, %{wrong_at: %DateTime{}, wrong_why: @why}} =
             ctx.suite |> kase() |> mark(ctx.admin)

    assert counted(ctx.suite) == 11
    assert Overview.numbers(ctx.admin).cases.all == before - 1
    assert %{state: :done, cases: 11, passing: 11} = run!(ctx.suite)

    # Asked alone it is not there to be run.
    assert {:error, _error} =
             Scope.update(ctx.suite, :ask, %{case_id: kase(ctx.suite).id}, ctx.admin)

    # Its source offers the same as before, so the reason stands.
    :ok = Shipped.in_step(ctx.suite)
    assert %{wrong_why: @why} = kase(ctx.suite)

    assert {:ok, %{wrong_at: nil, wrong_why: nil}} =
             Scope.update(kase(ctx.suite), :mark_right, %{}, ctx.admin)

    assert %{cases: 12, passing: 12} = run!(ctx.suite)
  end

  test "one its source writes anew counts again", ctx do
    {:ok, marked} = ctx.suite |> kase() |> mark(ctx.admin)

    # As an older version of the plugin wrote it.
    older = Ecto.Query.where("mishka_automation_eval_cases", id: type(^marked.id, :binary_id))
    {1, _rows} = MishkaAutomation.Repo.update_all(older, set: [input: %{"words" => "begin"}])

    :ok = Shipped.in_step(ctx.suite)

    assert %{wrong_at: nil, wrong_why: nil, input: %{"words" => "start a workflow"}} =
             kase(ctx.suite)
  end

  test "it needs a reason and the right to change the suite, and Safety keeps every one", ctx do
    one = kase(ctx.suite)
    assert {:error, %Ash.Error.Invalid{}} = mark(one, ctx.admin, "no")

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:evals"], site_id: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} = mark(one, reader)

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    assert {:error, _nothing_there} = mark(one, stranger)
    assert {:ok, %{wrong_why: @why}} = mark(one, ctx.master)

    safety = shipped!(ctx.site, "automation.safety")
    [first | _more] = Ash.load!(safety, :cases, tenant: ctx.site.id, authorize?: false).cases

    for person <- [ctx.admin, ctx.master] do
      assert {:error, error} = mark(first, person)
      assert Exception.message(error) =~ "Every case of this suite has to pass"
    end

    {:ok, agent} =
      Caller.builder(%{user: ctx.admin, site_id: ctx.site.id, group: "all", read_only: false})

    assert {:person, _tool, _rule} =
             Catalog.verdict_of(agent, "all", "automation:eval_case:mark_wrong")
  end

  test "a site admin marks it on the suite's page, finds it there and brings it back", ctx do
    path = Routes.eval_suite_path(ctx.suite.id, "cases")
    view = opened(ctx.conn, path)
    press(view, ctx.suite)
    view |> element("[data-testid=eval-case-wrong]") |> render_click()

    view
    |> form("#eval-wrong-window form")
    |> render_submit(%{"form" => %{"reason" => @why}})

    assert view |> render() |> unmarked() =~ "is out of the count"
    assert %{wrong_why: @why} = kase(ctx.suite)

    view = opened(ctx.conn, path)
    assert has_element?(view, "[data-testid=eval-case][data-wrong=true]", "Wrong")
    press(view, ctx.suite)
    assert view |> element("[data-testid=eval-case-wrong-said]") |> render() |> unmarked() =~ @why
    refute has_element?(view, "[data-testid=eval-case-run]")
    view |> element("[data-testid=eval-case-right]") |> render_click()
    assert %{wrong_at: nil} = kase(ctx.suite)

    safety = shipped!(ctx.site, "automation.safety")
    view = opened(ctx.conn, Routes.eval_suite_path(safety.id, "cases"))

    render_click(view, "eval_case", %{
      "id" => hd(Ash.load!(safety, :cases, tenant: ctx.site.id, authorize?: false).cases).id
    })

    assert has_element?(view, "[data-testid=eval-case-hold]")
    refute has_element?(view, "[data-testid=eval-case-wrong]")
  end

  defp press(view, suite), do: render_click(view, "eval_case", %{"id" => kase(suite).id})

  defp opened(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end
end
