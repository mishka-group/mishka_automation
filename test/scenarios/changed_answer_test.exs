# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.ChangedAnswerTest do
  @moduledoc """
  A workflow reads a supplier's price list and writes the prices into its log (#345). An admin
  remembers an answer as a good one in the Builder. One morning the supplier names `price` `amount`:
  the run stops at the step that read it, the card names the field, and nothing is written. The admin
  calls the new answer good too, which changes the draft and not the live version, and once it is
  published both answers go through.
  """
  # The net's stub is the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Evals.AnswerShape
  alias MishkaAutomation.{StepRun, Wait, Workflow}
  alias MishkaAutomationWeb.Routes

  @url "http://93.184.215.14/prices"
  @before %{"items" => [%{"name" => "Blue mug", "price" => 12}, %{"name" => "Tea", "price" => 4}]}
  @after_it %{
    "items" => [%{"name" => "Blue mug", "amount" => 12}, %{"name" => "Tea", "amount" => 4}]
  }

  setup [:set_req_test_to_shared, :serve_localhost!]

  setup %{site: site} do
    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

    master = create_admin("changed-answer-master@example.com")
    MishkaCmsCore.Accounts.AdminSite.keep(master, site.id)
    project = create_project!(actor: admin, tenant: site.id)
    %{admin: admin, master: master, project: project}
  end

  defp answers(answer) do
    stub_net(fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end)
  end

  defp workflow!(ctx, checks \\ []) do
    step = fn id, type, name, settings ->
      %{"id" => id, "group" => "main", "type" => type, "name" => name, "settings" => settings}
    end

    draft = %{
      "meta" => %{"name" => "Prices"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Prices"}],
      "steps" => [
        "list" |> step.("http", "Price list", %{"url" => @url}) |> Map.put("checks", checks),
        step.("write", "flow.log", "Write the prices", %{"message" => "Prices are in."})
      ],
      "pipes" => []
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp wrote?(ctx, run) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id and step_id == "write")
    |> Ash.exists?(opts(ctx))
  end

  defp card!(ctx, run),
    do: Wait |> Ash.Query.filter(run_id == ^run.id and state == :open) |> Ash.read_one!(opts(ctx))

  defp checks_of(conn, workflow) do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "list"))
    render_async(view)
    view |> element("#step-chip-checks") |> render_click()
    view
  end

  defp press(view, part),
    do: view |> element("[data-testid=answer-shape-#{part}]") |> render_click()

  defp saved(view, workflow) do
    render(view)
    render_async(view)
    render_async(view)
    Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false)
  end

  test "a field the supplier renamed stops the run at the step that read it, by its name", ctx do
    answers(@before)
    workflow = workflow!(ctx)
    first = run!(ctx, workflow)
    assert first.state == :succeeded

    conn = log_in(build_conn_for_host(), ctx.admin)
    {:ok, run_page, _html} = live(conn, Routes.run_path(first.id) <> "?step=list")
    way = Routes.builder_path(workflow.id, step: "list")
    assert has_element?(run_page, "[data-testid=run-good-answer][href='#{way}']")

    view = checks_of(conn, workflow)
    press(view, "look")
    assert has_element?(view, "[data-testid=answer-shape-difference]", "items[].price")
    press(view, "remember")
    assert has_element?(view, "[data-testid=answer-shape-field][data-path='items[].price']")

    good = saved(view, workflow)

    assert [%{"check" => "rule.answer_shape", "when_fails" => "hold"}] =
             hd(good.draft["steps"])["checks"]

    {:ok, live} = MishkaAutomation.publish_workflow(good, %{}, opts(ctx))

    assert %{state: :succeeded} = run!(ctx, live)

    answers(@after_it)
    held = run!(ctx, live)
    assert held.state == :waiting
    refute wrote?(ctx, held)
    assert %{decision: %{"body" => body}} = card!(ctx, held)
    assert unmarked(body) =~ "items[].price: it is missing, and every good answer had it"
    refute unmarked(body) =~ "items[].name"

    # The page of the admin is closed, else the master's only watches the draft.
    GenServer.stop(view.pid)
    view = checks_of(log_in(build_conn_for_host(), ctx.master), live)
    press(view, "look")
    assert has_element?(view, "[data-testid=answer-shape-difference]", "items[].amount")
    press(view, "remember")
    assert has_element?(view, "[data-testid=answer-shape-field][data-path='items[].amount']")
    draft = saved(view, live)

    ctx |> card!(held) |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, opts(ctx))
    drain()
    assert %{state: :succeeded} = MishkaAutomation.get_run!(held.id, opts(ctx))

    assert %{state: :waiting} = run!(ctx, live), "the live version still reads the first shape"
    {:ok, both} = MishkaAutomation.publish_workflow(draft, %{}, opts(ctx))
    assert %{state: :succeeded} = run!(ctx, both)
    answers(@before)
    assert %{state: :succeeded} = run!(ctx, both)
  end

  test "while its card is open the next start waits, and the pages of both say for what", ctx do
    shape = AnswerShape.remember(nil, @before, ~D[2026-12-24])
    check = %{"check" => "rule.answer_shape", "options" => %{"shape" => shape}}
    live = workflow!(ctx, [Map.put(check, "when_fails", "hold")])
    answers(@after_it)
    held = run!(ctx, live)
    card = card!(ctx, held)
    assert %{state: :held} = waits = run!(ctx, live)

    for person <- [ctx.admin, ctx.master] do
      conn = log_in(build_conn_for_host(), person)
      {:ok, page, _html} = live(conn, Routes.workflow_path(live.id))
      needs = page |> element("[data-testid=workflow-needs]") |> render() |> unmarked()
      assert needs =~ "answers another way"
      assert needs =~ "the service is asked every 15 minutes"
      refute needs =~ "The live version runs without it"
      assert has_element?(page, "[data-testid=workflow-needs] a[href*='#{held.id}']")

      assert has_element?(
               page,
               "[data-testid=workflow-answer-card][href$='card=#{card.id}']"
             )

      {:ok, run_page, _html} = live(conn, Routes.run_path(waits.id))
      assert run_page |> render() |> unmarked() =~ "answers another way"
    end

    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()
    for run <- [held, waits], do: assert(wrote?(ctx, run))
  end

  test "an outage says nothing about the shape, and a step without a good answer asks nothing",
       ctx do
    workflow = workflow!(ctx)
    conn = log_in(build_conn_for_host(), ctx.admin)
    view = checks_of(conn, workflow)
    press(view, "look")
    assert has_element?(view, "[data-testid=answer-shape-found]", "was not answered yet")
    refute has_element?(view, "[data-testid=answer-shape-remember]")
  end
end
