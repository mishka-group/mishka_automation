# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunWarnedWordsTest do
  @moduledoc """
  A run that ended with a warning says so wherever a run is told in words, a colour or a share: a
  person approved its card, its next step ended on an outcome nothing follows, and the step after
  that never ran. Every page reads the run's own `warned`, as a master and as the site's admin.
  """

  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Run
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomationWeb.Builder
  alias MishkaAutomationWeb.Overview.Page
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @root "/admin/dashboard/automation"

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin} do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.LookSteps)
    ctx = %{opts: [actor: admin, tenant: site.id]}

    ask = %{
      "id" => "ask",
      "group" => "ask",
      "type" => "approval",
      "name" => "Ask first",
      "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:admin"]}
    }

    look = &%{"id" => &1, "group" => &1, "type" => "test.look", "name" => &2, "settings" => %{}}

    draft = %{
      "meta" => %{"name" => "Looks and writes"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ~w(ask look write), do: %{"key" => key, "name" => key}),
      "steps" => [ask, look.("look", "Look"), look.("write", "Write")],
      "pipes" => [
        %{"from" => "ask", "to" => "look", "on" => "approved"},
        %{"from" => "look", "to" => "write", "on" => "ok"}
      ]
    }

    {:ok, Map.put(ctx, :draft, draft)}
  end

  defp run!(ctx, outcome, more \\ %{}) do
    workflow = ctx[:workflow] || workflow!(ctx)

    run =
      %{workflow_id: workflow.id, input: %{"outcomes" => %{"look" => outcome}}}
      |> Map.merge(more)
      |> start_run!(ctx.opts)

    drain()

    for wait <- MishkaAutomation.list_waits!(ctx.opts), wait.run_id == run.id do
      MishkaAutomation.answer_wait!(wait, %{"answer" => "approved"}, ctx.opts)
    end

    drain()
    MishkaAutomation.get_run!(run.id, ctx.opts ++ [load: [:shown_state, :ended_on]])
  end

  defp workflow!(ctx),
    do: published_workflow!(%{project_id: ctx.project.id, draft: ctx.draft}, ctx.opts)

  # The site's admin, and a master who works in that site.
  defp conns(ctx) do
    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
    for person <- [ctx.admin, master], do: log_in(build_conn_for_host(), person)
  end

  test "the runs' lists, their filters and their file call it finished with a warning", ctx do
    workflow = workflow!(ctx)
    ctx = Map.put(ctx, :workflow, workflow)
    capped = run!(ctx, "capped")
    well = run!(ctx, "ok")

    assert %{state: :succeeded, asked: true, shown_state: :warned} = capped
    assert %{state: :succeeded, asked: true, shown_state: :asked} = well

    for conn <- conns(ctx) do
      {:ok, view, _html} = live(conn, "#{@root}/workflows/#{workflow.id}?tab=runs")
      render_async(view)
      render_async(view)
      assert has_element?(view, "[data-testid=runs-result-warned]", "1")
      assert has_element?(view, "[data-testid=runs-result-ok]", "1")
      assert has_element?(view, "[data-testid=runs-result-asked]", "1")
      assert has_element?(view, "[data-state=warned]", "Finished with a warning")

      view |> element("[data-testid=runs-result-warned]") |> render_click()
      render_async(view)
      render_async(view)
      refute has_element?(view, "[data-testid=run-row]", "Finished, asked a person")
      assert has_element?(view, "[data-testid=run-row]", "Finished with a warning")
    end

    assert "warned" in RunList.states()

    listed = fn word ->
      Run
      |> Ash.Query.for_read(:list, %{state: word}, ctx.opts)
      |> Ash.read!()
      |> Enum.map(& &1.id)
    end

    assert listed.("warned") == [capped.id]
    assert listed.("finished") == [well.id]

    assert %{well: 1, asked: 1, total: 2, well_share: 0.5} =
             RunList.run_counts(ctx.admin, "today")

    {csv, 2} =
      MishkaAutomation.Run.Export.make(
        %MishkaAutomation.RunExport{range: :today, format: :csv, columns: []},
        ctx.admin
      )

    assert csv =~ ",warned,"
  end

  test "no share, square, bar or sentence of its workflow counts it as finished well", ctx do
    workflow = workflow!(ctx)
    run = run!(Map.put(ctx, :workflow, workflow), "capped")

    {:ok, view, _html} = live(ctx.conn, "#{@root}/workflows/#{workflow.id}")
    render_async(view)
    assert unmarked(render(view)) =~ "0% of its finished runs went well"
    banner = "[data-testid=workflow-banner][data-kind=warned]"

    assert has_element?(
             view,
             banner,
             words("Healthy. Run ##{run.number} finished with a warning just now.")
           )

    refute has_element?(view, "[data-testid=workflow-banner]", "finished well")

    read =
      Ash.load!(
        workflow,
        [:well_share, :recent, recent_runs: [:state, :asked, :warned]],
        ctx.opts
      )

    assert read.well_share == 0.0
    assert %{"finished" => 1, "well" => 0} = read.recent
    assert List.first(WorkflowParts.history(read)) == :warned

    assert {:ok, bars} = Page.pulse(ctx.admin, "24h")
    assert %{ok: 0, asked: 0, warned: 1, total: 1} = List.last(bars)

    builder = %{id: workflow.id, actor: ctx.admin, token: nil}
    assert {:ok, %{line: line} = overlay} = Builder.Live.overlay(:opened, %{}, builder)
    assert unmarked(line) =~ "It finished with a warning"
    assert Builder.RunLog.text(overlay.run) =~ "It finished with a warning"

    assert {:ok, lines} =
             MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Show.journal(run, ctx.admin)

    assert List.last(lines).message == "Run finished with a warning"
  end

  test "its answered card says the warning and which step after it did not run", ctx do
    run = run!(ctx, "capped")
    [card] = MishkaAutomation.list_waits!(ctx.opts)

    for conn <- conns(ctx) do
      {:ok, view, _html} = live(conn, "#{@root}/decisions?tab=answered&card=#{card.id}")
      render_async(view)

      assert view |> element("[data-testid=result-box]") |> render() |> unmarked() |> text() =~
               ~s(finished with a warning: "Look" ended with)

      refute has_element?(view, "[data-testid=result-box]", "went on and finished.")
      assert has_element?(view, "[data-testid=chosen-next-title]", "The steps after this card")

      assert ["Look", "Write" <> _own_and_not_run] =
               for(row <- rows(view), do: row |> String.replace(~r/^\d+\s*/, ""))
               |> Enum.map(&String.replace(&1, ~r/^Look.*/s, "Look"))

      assert Enum.map(rows(view), &(&1 =~ "did not run")) == [false, true]
    end

    assert run.warned
  end

  test "its answered card names every step that did not run, past the next one that asks", ctx do
    [ask | _looks] = ctx.draft["steps"]

    more =
      for id <- ~w(sign send file) do
        type = if id == "sign", do: "approval", else: "test.look"
        settings = if id == "sign", do: ask["settings"], else: %{}
        %{"id" => id, "group" => id, "type" => type, "name" => id, "settings" => settings}
      end

    pipes = [
      %{"from" => "write", "to" => "sign"},
      %{"from" => "sign", "to" => "send", "on" => "approved"},
      %{"from" => "send", "to" => "file", "on" => "ok"}
    ]

    draft =
      ctx.draft
      |> Map.update!(
        "groups",
        &(&1 ++ for(key <- ~w(sign send file), do: %{"key" => key, "name" => key}))
      )
      |> Map.update!("steps", &(&1 ++ more))
      |> Map.update!("pipes", &(&1 ++ pipes))

    run = run!(%{ctx | draft: draft}, "capped")
    [card] = MishkaAutomation.list_waits!(ctx.opts)
    assert run.ended_on == "capped"
    assert Enum.map(card.decision["next"], & &1["id"]) == ["look", "write"]

    {:ok, view, _html} = live(ctx.conn, "#{@root}/decisions?tab=answered&card=#{card.id}")
    render_async(view)
    assert [_look, "2 Write" <> _, "3 sign did not run", "4 send did not run", last] = rows(view)
    assert last == "5 file did not run"

    # The steps come with the deck's one read of the cards, for every card on it.
    waits = AshPostgres.DataLayer.Info.table(MishkaAutomation.Wait)
    loads = MishkaAutomationWeb.Decisions.Parts.run_loads()

    {[read], sources} =
      queries(fn -> MishkaAutomation.deck_answered!(ctx.opts ++ [load: loads]) end)

    assert read.run_stopped_short["from"] == "look"
    assert Enum.count(sources, &(&1 == waits)) == 1
    refute "mishka_automation_versions" in sources
  end

  test "a run of one step that ended with a warning in its trial says so", ctx do
    warned = run!(ctx, "capped", %{sandbox: true})
    assert warned.shown_state == :warned
    assert MishkaAutomation.Template.Page.Try.outcome(warned) == :warned

    {:ok, view, _html} = live(ctx.conn, "#{@root}/runs/#{warned.id}")
    assert has_element?(view, "[data-testid=run-panel][data-panel=sandbox]")
    assert has_element?(view, "[data-testid=run-state]", "Finished with a warning")
  end

  defp rows(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-testid=chosen-next] li")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.replace(~r/\s+/, " ") |> String.trim()))
  end

  defp text(html),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.replace(~r/\s+/, " ")
end
