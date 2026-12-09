# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunPageGroupCardsTest do
  @moduledoc """
  One run's page (#57) of a run whose "together" group asked three people: the finished panel
  counts what its people did in every branch, the lane shows each approval step's own answer and
  time (not its group's branch count), and "What each step did" lists each step of the group.
  """

  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  @root "/admin/dashboard/automation/runs/"

  setup :serve_localhost!

  setup :automation_site

  setup %{site: site, admin: admin}, do: %{opts: [actor: admin, tenant: site.id]}

  defp ask(index),
    do: %{
      "id" => "a#{index}",
      "group" => "start",
      "type" => "approval",
      "name" => "Approve as team #{index}",
      "settings" => %{"prompt" => "Team #{index}: go on?", "answered_by" => ["role:admin"]}
    }

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Three teams"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "start",
          "name" => "Start",
          "mode" => "together",
          "rules" => %{"join" => "approvals", "count" => 2}
        }
      ],
      "steps" => Enum.map(1..3, &ask/1),
      "pipes" => []
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()
    run
  end

  defp cards(ctx, run) do
    ctx.opts
    |> MishkaAutomation.list_waits!()
    |> Enum.filter(&(&1.run_id == run.id and &1.kind == :decision))
    |> Map.new(&{&1.step_id, &1})
  end

  defp answer!(ctx, card, answer) do
    MishkaAutomation.answer_wait!(card, %{"answer" => answer, "note" => "Checked."}, ctx.opts)
    drain()
  end

  defp expire!(ctx, card) do
    card
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()
  end

  defp text(view, selector), do: view |> element(selector) |> render()

  defp step_row?(view, index, word),
    do:
      has_element?(
        view,
        "[data-testid=run-step-row]",
        ~r/Approve as team #{index}[\s\S]*#{word}/
      )

  test "a card nobody answered and two approvals: each step says its own answer", ctx do
    run = run!(ctx)
    %{"a1" => one, "a2" => two, "a3" => three} = cards(ctx, run)

    expire!(ctx, one)
    answer!(ctx, two, "approved")
    answer!(ctx, three, "approved")

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    finished = text(view, "[data-testid=run-finished-text]")
    assert finished =~ "2 steps were approved."
    assert finished =~ "One card ended with no answer."
    refute finished =~ "approved one step"

    one_meta = text(view, "[data-testid=run-lane-meta-a1]")
    assert one_meta =~ "Ended, no answer"
    refute one_meta =~ "branches"

    for id <- ["a2", "a3"] do
      meta = text(view, "[data-testid=run-lane-meta-#{id}]")
      assert meta =~ "Approved"
      refute meta =~ "branches"
    end

    for {index, word} <- [{1, "Ended, no answer"}, {2, "Approved"}, {3, "Approved"}] do
      assert step_row?(view, index, word)
    end
  end

  test "a rejected card in the group reads Rejected in the lane and the steps", ctx do
    run = run!(ctx)
    %{"a1" => one, "a2" => two, "a3" => three} = cards(ctx, run)

    answer!(ctx, one, "rejected")
    answer!(ctx, two, "approved")
    answer!(ctx, three, "approved")

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    assert text(view, "[data-testid=run-lane-meta-a1]") =~ "Rejected"
    assert step_row?(view, 1, "Rejected")

    finished = text(view, "[data-testid=run-finished-text]")
    assert finished =~ "2 steps were approved."
    assert finished =~ "One step was rejected."
  end
end
