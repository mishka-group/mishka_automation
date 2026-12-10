# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunPageGroupCardsTest do
  @moduledoc """
  One run's page (#57) of a run whose "together" group asked three people: the finished panel
  counts what its people did in every branch, the lane's pill of each approval step says its own
  answer in the answer's tone (never "Done") with its time under it (not its group's branch
  count), and "What each step did" lists each step of the group with the same words and tone. A
  group that got too few approvals says how many were approved, needed and refused.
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

  defp lane_pill(view, id) do
    pill = element(view, "[data-testid=run-lane-step-#{id}] [data-tone]")
    html = render(pill)
    [tone] = html |> LazyHTML.from_fragment() |> LazyHTML.attribute("data-tone")
    {html |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.trim(), tone}
  end

  defp result_tone(view, word) do
    [tone] =
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-testid=run-step-result]")
      |> Enum.filter(&(LazyHTML.text(&1) =~ word))
      |> Enum.flat_map(&LazyHTML.attribute(&1, "data-tone"))
      |> Enum.uniq()

    tone
  end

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

    assert lane_pill(view, "a1") == {"Ended, no answer", "mute"}
    assert lane_pill(view, "a2") == {"Approved", "ok"}
    assert lane_pill(view, "a3") == {"Approved", "ok"}

    for id <- ["a1", "a2", "a3"] do
      refute text(view, "[data-testid=run-lane-step-#{id}]") =~ "Done"
      meta = text(view, "[data-testid=run-lane-meta-#{id}]")
      refute meta =~ "branches"
      refute meta =~ "Approved"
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

    assert lane_pill(view, "a1") == {"Rejected", "bad"}
    assert step_row?(view, 1, "Rejected")
    assert result_tone(view, "Rejected") == "bad"
    assert result_tone(view, "Approved") == "ok"

    finished = text(view, "[data-testid=run-finished-text]")
    assert finished =~ "2 steps were approved."
    assert finished =~ "One step was rejected."
  end

  test "too few approvals: each step's pill says its own end, and the failure counts them plainly",
       ctx do
    run = run!(ctx)
    %{"a1" => one, "a2" => two, "a3" => three} = cards(ctx, run)

    expire!(ctx, one)
    answer!(ctx, two, "approved")
    answer!(ctx, three, "rejected")

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    assert lane_pill(view, "a1") == {"Ended, no answer", "mute"}
    assert lane_pill(view, "a2") == {"Approved", "ok"}
    assert lane_pill(view, "a3") == {"Rejected", "bad"}
    assert result_tone(view, "Ended, no answer") == "mute"

    sentence = "Too few were approved: 1 of 3 approved, 2 needed (2 refused)"
    html = render(view)
    assert html =~ sentence
    refute html =~ "were refused"

    assert has_element?(
             view,
             "[data-testid=run-journal-line]",
             sentence <> ". The run stopped."
           )
  end
end
