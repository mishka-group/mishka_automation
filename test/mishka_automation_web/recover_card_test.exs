# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RecoverCardTest do
  @moduledoc """
  The card of a group that failed and asks a person (#414) is answered with its own three buttons, on
  Decisions, on a phone and on the run's page: the run tries the group again, goes on or stops. It is
  never approved or rejected, whatever a page or a caller sends.
  """
  # serve_localhost!/1 caches the master site for the node; the job queue is every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Test.Work
  alias MishkaAutomationWeb.Decisions.Press
  alias MishkaAutomationWeb.Routes

  @moduletag :capture_log

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
    {:ok, opts: [actor: ctx.admin, tenant: ctx.site.id]}
  end

  defp asking!(ctx, work) do
    step = fn id, group ->
      %{
        "id" => id,
        "type" => "test.work",
        "name" => id,
        "group" => group,
        "retry" => %{"max_attempts" => 1}
      }
    end

    draft = %{
      "meta" => %{"name" => "Ask"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.items", "retry" => %{"then" => "ask"}}
        },
        %{"key" => "after", "name" => "After"}
      ],
      "steps" => [step.("get", "each"), step.("last", "after")],
      "pipes" => [%{"from" => "each", "to" => "after"}]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id, input: %{"items" => [work]}}, ctx.opts)
    drain()
    {run, card(ctx, run)}
  end

  defp card(ctx, run) do
    ctx.opts
    |> MishkaAutomation.list_waits!()
    |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
  end

  defp open!(ctx, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(ctx.admin) |> live(path)
    settled(view)
    view
  end

  defp press!(view, testid) do
    view |> element("[data-testid=#{testid}]") |> render_click()
    settled(view)
    view
  end

  defp stop!(view, testid, why) do
    press!(view, testid)
    view |> form("#admin-question-dialog", %{"reason" => why}) |> render_submit()
    settled(view)
  end

  defp ended(ctx, run) do
    drain()
    MishkaAutomation.get_run!(run.id, ctx.opts)
  end

  test "on Decisions it has its three ways and no Approve or Reject, and Try it again runs the group again",
       ctx do
    {run, card} = asking!(ctx, %{"fail_once" => "x"})
    view = open!(ctx, Routes.decisions_path(card.id))

    for place <- ["chosen-way", "phone-way"], way <- ~w(again carry_on stop) do
      assert has_element?(view, "[data-testid=#{place}-#{way}]")
    end

    for button <- ~w(chosen-approve chosen-reject phone-approve phone-reject) do
      refute has_element?(view, "[data-testid=#{button}]")
    end

    press!(view, "chosen-way-again")

    run = ended(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["last"]["outcome"] == "ok"

    answered = Ash.get!(MishkaAutomation.Wait, card.id, tenant: ctx.site.id, authorize?: false)
    assert unmarked(answered.then_text) == "The group is tried again"
  end

  test "Carry on from a phone goes on without the group", ctx do
    {run, card} = asking!(ctx, %{"fail" => true})
    ctx |> open!(Routes.decisions_path(card.id)) |> press!("phone-way-carry_on")

    run = ended(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["last"]["outcome"] == "ok"
  end

  test "Stop the run from Decisions needs no reason", ctx do
    {run, card} = asking!(ctx, %{"fail" => true})
    ctx |> open!(Routes.decisions_path(card.id)) |> stop!("chosen-way-stop", "")

    run = ended(ctx, run)
    assert run.state == :failed
    assert unmarked(run.error) =~ "A person stopped the run."
  end

  test "the run's page has the three ways too, and Stop the run keeps the reason", ctx do
    {run, _card} = asking!(ctx, %{"fail" => true})
    view = open!(ctx, Routes.run_path(run.id))

    for way <- ~w(again carry_on stop),
        do: assert(has_element?(view, "[data-testid=run-way-#{way}]"))

    refute has_element?(view, "[data-testid=run-approve]")
    refute has_element?(view, "[data-testid=run-reject]")

    stop!(view, "run-way-stop", "The shop is closed")

    run = ended(ctx, run)
    assert run.state == :failed
    assert run.error =~ "The shop is closed"
  end

  test "an approval or a refusal is refused, whoever sends it", ctx do
    {run, card} = asking!(ctx, %{"fail" => true})

    for answer <- [
          %{"answer" => "approved"},
          %{"answer" => "rejected", "note" => "No"},
          %{"answer" => %{"way" => "again"}},
          %{}
        ] do
      assert {:error, error} = MishkaAutomation.answer_wait(card, answer, ctx.opts)
      assert unmarked(Exception.message(error)) =~ "Pick one: try it again, carry on, or stop"
    end

    press = %{"card" => card.id, "id" => card.id, "version" => to_string(Press.version(card))}
    ctx |> open!(Routes.decisions_path(card.id)) |> render_click("approve", press)
    ctx |> open!(Routes.run_path(run.id)) |> render_click("approve", press)

    assert card(ctx, run).id == card.id
  end
end
