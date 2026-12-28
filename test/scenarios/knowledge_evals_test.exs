# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.KnowledgeEvalsTest do
  @moduledoc """
  A site admin keeps Knowledge honest with its eval suite: two cases added on the suite's page,
  run with Run it now, pass 1 of 2 (the parcels note was marked old, so no search returns it);
  the note is edited back to fresh on its page, the suite runs again and passes 2 of 2. Each run is
  told on the suite's topics (`MishkaAutomation.Topics.eval/1`) and by its span, and the open
  page and Knowledge's Evals button follow the numbers.

  The pages serve `localhost`, which the node caches, so this module runs on its own
  (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.ConnCase, only: [settled: 1]
  import MishkaAutomation.Test.Knowledge, only: [index!: 1]
  import MishkaAutomation.Test.KnowledgeEval, only: [drain!: 0, last_run: 1, assert_case: 3]

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{EvalRun, EvalSuite, KnowledgeNote}
  alias MishkaAutomation.Knowledge.Eval
  alias MishkaAutomationWeb.Routes

  setup ctx do
    refunds =
      note!(ctx,
        title: "Refund policy",
        text: "A refund is paid within fourteen days of the request."
      )

    parcels =
      ctx
      |> note!(title: "Parcels", text: "Parcels leave the warehouse every Monday and Thursday.")
      |> Generator.knowledge_note_life(:make_old,
        why: "The warehouse moved",
        actor: ctx.site_admin
      )
      |> Generator.generate()

    index!(ctx.site)
    %{refunds: refunds, parcels: parcels}
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map_join(
      " ",
      &(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" "))
    )
  end

  defp suite(ctx) do
    EvalSuite
    |> Ash.Query.filter(part == :knowledge)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp add_case!(view, name, question, note) do
    view |> element("[data-testid=eval-suite-add]") |> render_click()

    view
    |> form("#eval-case-window form")
    |> render_submit(%{
      "form" => %{
        "name" => name,
        "question" => question,
        "note_ids" => [note.id],
        "within" => "3"
      }
    })
  end

  defp run_now!(view) do
    view |> element("[data-testid=eval-suite-run]") |> render_click()
    drain!()
  end

  # The runs the suite's topic told, in order, from the mailbox: all of them are there once
  # `drain!/0` answers, since the eval job ran in the test's own process.
  defp told(topic, seen \\ []) do
    receive do
      %Phoenix.Socket.Broadcast{topic: ^topic, payload: %{data: %EvalRun{} = run}} ->
        told(topic, [run | seen])
    after
      0 -> Enum.reverse(seen)
    end
  end

  test "a failing case passes after its note is fixed, and the number moves from 1 of 2 to 2 of 2",
       ctx do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    for topic <- MishkaAutomation.Topics.eval(ctx.site.id), do: :ok = endpoint.subscribe(topic)
    runs_topic = "automation:eval_run:#{ctx.site.id}:changed"
    ref = watch_telemetry([Eval.span_event() ++ [:stop]])

    page = open(ctx.site_admin_conn, Routes.eval_suite_path("knowledge"))
    add_case!(page, "refunds", "how many days does a refund take", ctx.refunds)
    add_case!(page, "parcels", "which days do parcels leave the warehouse", ctx.parcels)
    assert text(page, "[data-testid=eval-suite-cases-count]") == "2 cases"

    run_now!(page)

    assert %EvalRun{state: :done, cases: 2, passing: 1, passed: false} = last_run(suite(ctx))
    assert %EvalRun{state: :done, cases: 2, passing: 1} = List.last(told(runs_topic))

    assert_received {[:mishka_cms, :automation_knowledge, :eval, :stop], ^ref,
                     %{cases: 2, passing: 1}, _meta}

    assert_case(last_run(suite(ctx)), "refunds", state: :pass, rank: 1)
    assert %{passed: false} = assert_case(last_run(suite(ctx)), "parcels", [])

    render_async(page)
    assert text(page, "[data-testid=eval-suite-pill]") == "1 of 2 pass"

    knowledge = open(ctx.site_admin_conn, Routes.knowledge_path())
    assert text(knowledge, "[data-testid=knowledge-evals]") == "Evals: 1 of 2 pass"

    {:ok, note, _html} = open_knowledge(ctx.site_admin_conn, :note, ctx.parcels)
    note |> element("[data-testid=knowledge-note-head-edit]") |> render_click()

    note
    |> form("#knowledge-note-edit-window form")
    |> render_submit(%{
      "form" => %{
        "title" => "Parcels",
        "summary" => "Parcels leave the new warehouse every Monday and Thursday.",
        "what_changed" => "The new warehouse"
      }
    })

    assert %{state: :fresh, version_number: 2} =
             Ash.get!(KnowledgeNote, ctx.parcels.id, tenant: ctx.site.id, authorize?: false)

    index!(ctx.site)
    run_now!(page)

    assert %EvalRun{state: :done, cases: 2, passing: 2, passed: true} = last_run(suite(ctx))
    assert %EvalRun{state: :done, passing: 2} = List.last(told(runs_topic))

    assert_received {[:mishka_cms, :automation_knowledge, :eval, :stop], ^ref,
                     %{cases: 2, passing: 2}, _meta}

    assert_case(last_run(suite(ctx)), "parcels", state: :pass, rank: 1, passed: true)

    render_async(page)
    assert text(page, "[data-testid=eval-suite-pill]") == "2 of 2 pass"

    knowledge = open(ctx.site_admin_conn, Routes.knowledge_path())
    assert text(knowledge, "[data-testid=knowledge-evals]") == "Evals: 2 of 2 pass"
  end
end
