# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunReceiptTest do
  @moduledoc """
  One run says what the CMS itself verified of a step's change (#341): a real workflow makes a real
  redirect, its step says "Receipt: verified" and opens the trace in the Control room; one whose
  redirect something else moved stays green and says in rose where its receipt failed. The line is
  drawn when the receipt is saved, on the page that is open, for a site admin and a master, and for
  nobody who may not read receipts. An agent's call says the same on its turn.
  """
  # serve_localhost!/1 caches the master site for the node; the core's receipts switch, the step
  # types and the stand-in's provider are the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Receipts.Writer
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.{StepRun, Tools}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaAutomationWeb.Run.ReceiptLine
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @create "runtime:redirect:create"
  @root "/admin/dashboard/automation/runs/"
  @line "[data-testid=run-receipt]"
  @call "[data-testid=run-turn-call-receipt]"

  @areas [
    "admin:dashboard:automation:*",
    "admin:dashboard:runtime:redirect",
    "admin:dashboard:agent:receipts"
  ]

  setup :serve_localhost!

  setup %{site: site},
    do: %{admin: create_user_with_permissions!(@areas, site_id: site.id)}

  setup :automation_site

  setup ctx do
    Fixture.install!(ctx.site.id)
    Fixture.keep!()
    {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :alone)
    %{ref: watch_telemetry([Writer.saved_event()])}
  end

  defp run!(ctx, step) do
    draft = %{
      "meta" => %{"name" => "Old address"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [Map.merge(%{"id" => "use", "group" => "g", "name" => "Send it on"}, step)]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    run
  end

  defp tool_step(from),
    do: %{
      "type" => "cms.tool_call",
      "settings" => %{
        "tool" => @create,
        "args" => %{"from_path" => from, "to" => "/new", "active" => false}
      }
    }

  defp saved!(ref) do
    assert_receive {[:mishka_cms, :automation_receipts, :saved], ^ref, _count,
                    %{writer: Writer, receipt_ids: [id]}}

    id
  end

  defp conn_of(permissions, opts),
    do:
      permissions
      |> create_user_with_permissions!(opts)
      |> then(&log_in(build_conn_for_host(), &1))

  test "a step says its receipt is verified, and opens its trace, for a site admin and a master",
       ctx do
    run = run!(ctx, tool_step("/old"))
    id = saved!(ctx.ref)

    # `ctx.conn` is a master's.
    for conn <- [log_in(build_conn_for_host(), ctx.admin), ctx.conn] do
      {:ok, view, _html} = live(conn, @root <> run.id)

      assert view |> element(@line <> "[data-status=verified]") |> render() |> unmarked() =~
               "Receipt: verified"

      assert {:ok, control, _html} =
               view |> element(@line) |> render_click() |> follow_redirect(conn)

      render_async(control)
      assert has_element?(control, "[data-testid=control-receipt-trace]", id)
      assert has_element?(control, "[data-testid=control-receipt-stage]", "Read back from the")
    end
  end

  test "a green step whose row says otherwise says where its receipt failed", ctx do
    Fixture.move_new_redirects!()
    run = run!(ctx, tool_step("/old"))
    saved!(ctx.ref)
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)

    assert has_element?(view, "[data-testid=run-record-state][data-state=done]")

    assert view |> element(@line <> "[data-status=failed]") |> render() |> unmarked() =~
             "Receipt: failed at Read back from the database"

    assert view |> element("[data-testid=run-lane]") |> render() |> unmarked() =~ "receipt failed"
  end

  test "the Trust tab says how many of a workflow's changes the CMS verified, to who may read them",
       ctx do
    run = run!(ctx, tool_step("/old"))
    saved!(ctx.ref)
    path = "/admin/dashboard/automation/workflows/#{run.workflow_id}?tab=trust"
    line = "[data-testid=trust-receipts]"

    for conn <- [log_in(build_conn_for_host(), ctx.admin), ctx.conn] do
      {:ok, view, _html} = live(conn, path)
      render_async(view)

      assert view |> element(line) |> render() |> unmarked() =~
               "checked the change its tools made in the last 30 days: 1 verified, 0 failed"
    end

    {:ok, view, _html} =
      live(conn_of(["admin:dashboard:automation:*"], site_id: ctx.site.id), path)

    render_async(view)
    refute has_element?(view, line)
  end

  test "a person who may read the run and not its receipt sees no line", ctx do
    run = run!(ctx, tool_step("/old"))
    saved!(ctx.ref)

    conn = conn_of(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    {:ok, view, _html} = live(conn, @root <> run.id)
    assert has_element?(view, "[data-testid=run-record]")
    refute has_element?(view, @line)
  end

  test "the line is drawn when the receipt is saved, and a page with no receipt reads none",
       ctx do
    run = run!(ctx, tool_step("/old"))
    id = saved!(ctx.ref)
    [step_run] = step_runs(run, opts(ctx))
    receipt = MishkaAutomation.get_receipt!(id, authorize?: false)
    late = "rcpt_" <> String.duplicate("a", 26)
    Ash.Seed.update!(step_run, %{receipt_id: late})

    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    refute has_element?(view, @line)

    later = Fixture.receipt(ctx.site.id, operation: @create, ui: :pending)
    Fixture.save!(ctx.site.id, %{later | id: late, visibility: receipt.visibility})
    render(view)
    assert has_element?(view, @line, "verified")

    Ash.Seed.update!(step_run, %{receipt_id: nil})

    {_read, tables} =
      queries(fn -> MishkaAutomation.Receipts.of([nil], ctx.admin, ctx.site.id) end)

    assert tables == []
  end

  describe "a step that runs once for each item" do
    @items "[data-testid=run-items-receipts]"

    setup ctx do
      each = %{"key" => "all", "name" => "All", "mode" => "for_each"}
      step = Map.merge(tool_step("{{item}}"), %{"id" => "use", "group" => "all", "name" => "Use"})

      draft = %{
        "meta" => %{"name" => "Old addresses"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [
          %{"key" => "start", "name" => "Start"},
          Map.put(each, "rules", %{"items" => "input.paths"})
        ],
        "steps" => [step]
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> published_workflow!(opts(ctx))
        |> at_level!(4)

      paths = Enum.map(1..4, &"/old-#{&1}")
      run = start_run!(%{workflow_id: workflow.id, input: %{"paths" => paths}}, opts(ctx))
      drain()
      ids = all_saved!(ctx.ref, length(paths))
      [first | _rest] = ids

      receipt =
        first
        |> MishkaAutomation.get_receipt!(authorize?: false)
        |> Ash.Seed.update!(%{status: :failed})

      %{run: run, failed: first, ids: ids, seen_by: receipt.visibility}
    end

    test "says how the receipts of its items ended, and the failed ones open in the Control room",
         ctx do
      # Another run's failed receipt is no part of it.
      other = Fixture.save!(ctx.site.id, operation: @create, failed: true)

      for conn <- [log_in(build_conn_for_host(), ctx.admin), ctx.conn] do
        {:ok, view, _html} = live(conn, @root <> ctx.run.id <> "?step=use")
        said = view |> element(@items) |> render() |> unmarked()
        assert said =~ "3 verified" and said =~ "1 failed"
        refute said =~ "not verified"

        assert {:ok, control, _html} =
                 view
                 |> element(@items <> " a[data-status=failed]")
                 |> render_click()
                 |> follow_redirect(conn)

        render_async(control)
        assert has_element?(control, "[data-testid=control-line][data-receipt=#{ctx.failed}]")
        assert control |> render() |> LazyHTML.from_fragment() |> receipts() == [ctx.failed]
        refute has_element?(control, "[data-receipt=#{other.receipt_id}]")
      end
    end

    # The writer saves what waits for it together, so four receipts come in one to four messages.
    defp all_saved!(_ref, 0), do: []

    defp all_saved!(ref, left) do
      assert_receive {[:mishka_cms, :automation_receipts, :saved], ^ref, _count,
                      %{writer: Writer, receipt_ids: ids}}

      ids ++ all_saved!(ref, left - length(ids))
    end

    defp receipts(html),
      do:
        html |> LazyHTML.query("[data-testid=control-line]") |> LazyHTML.attribute("data-receipt")

    test "an item tried again counts by its last try, in one query however many items", ctx do
      again = Fixture.save!(ctx.site.id, operation: @create, visibility: ctx.seen_by)

      StepRun
      |> Ash.Query.filter(receipt_id == ^ctx.failed)
      |> Ash.read_one!(opts(ctx))
      |> Map.take([:site_id, :run_id, :branch_id, :step_id, :type, :visit])
      |> Map.merge(%{
        attempt: 2,
        execution_id: "again",
        key: "again",
        receipt_id: again.receipt_id
      })
      |> then(&Ash.Seed.seed!(StepRun, &1))

      full = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)

      {counts, tables} =
        queries(fn -> MishkaAutomation.Receipts.of_items(ctx.run, "use", full) end)

      assert {counts, length(tables)} == {%{verified: 4}, 1}
    end

    test "a receipt saved while the page is open is counted on it", ctx do
      [_first, second | _rest] = ctx.ids
      late = "rcpt_" <> String.duplicate("b", 26)

      StepRun
      |> Ash.Query.filter(receipt_id == ^second)
      |> Ash.read_one!(opts(ctx))
      |> Ash.Seed.update!(%{receipt_id: late})

      {:ok, view, _html} = live(ctx.conn, @root <> ctx.run.id <> "?step=use")
      assert view |> element(@items) |> render() |> unmarked() =~ "2 verified"
      settled = watch_telemetry([LivePage.settled_event()])

      receipt = Fixture.receipt(ctx.site.id, operation: @create, visibility: ctx.seen_by)
      Fixture.save!(ctx.site.id, %{receipt | id: late})
      assert_receive {[:mishka_cms, :live_page, :settled], ^settled, _count, _page}
      render(view)
      assert view |> element(@items) |> render() |> unmarked() =~ "3 verified"
    end

    test "says nothing to who may not read receipts, nor while the CMS keeps none", ctx do
      conn = conn_of(["admin:dashboard:automation:*"], site_id: ctx.site.id)
      {:ok, view, _html} = live(conn, @root <> ctx.run.id <> "?step=use")
      assert has_element?(view, "[data-testid=run-record]")
      refute has_element?(view, @items)

      MishkaCmsCore.Agent.Receipts.switch(false)
      {:ok, view, _html} = live(ctx.conn, @root <> ctx.run.id <> "?step=use")
      refute has_element?(view, @items)
    end
  end

  test "each status has its words" do
    line = &ReceiptLine.text(Map.merge(%{stages: [], required: []}, &1))
    assert line.(%{status: :verified}) == "Receipt: verified"
    assert line.(%{status: :partial}) == "Receipt: partly verified"
    assert line.(%{status: :unverified}) == "Receipt: not verified"

    stages = [%{"kind" => "db_read_back", "name" => "db_read_back", "status" => "failed"}]

    assert unmarked(line.(%{status: :failed, stages: stages})) ==
             "Receipt: failed at Read back from the database"
  end

  test "an agent's call that answered ok says on its turn that the CMS did not verify it", ctx do
    Fixture.move_new_redirects!()
    run = agent!(ctx, "It was not verified, look at it.")
    id = saved!(ctx.ref)

    turn = first_turn(ctx)
    assert [%{"state" => "ran", "receipt" => ^id, "result" => result}] = turn.calls
    assert result =~ ~s("stopped_at":"db_read_back")

    {:ok, view, _html} = live(ctx.conn, @root <> run.id <> "?tab=ai.turns&step=use")

    assert view |> element(@call <> "[data-status=failed]") |> render() |> unmarked() =~
             "Receipt: failed at Read back from the database"

    assert Enum.all?(step_runs(run, opts(ctx)), &match?(%StepRun{receipt_id: nil}, &1))
  end

  test "an agent's call names its verified receipt, and opens it", ctx do
    agent!(ctx, "The address is sent on.")
    id = saved!(ctx.ref)

    assert [%{"state" => "ran", "receipt" => ^id}] = first_turn(ctx).calls

    {:ok, view, _html} =
      live(ctx.conn, @root <> first_turn(ctx).run_id <> "?tab=ai.turns&step=use")

    assert view |> element(@call <> "[data-status=verified]") |> render() |> unmarked() =~
             "Receipt: verified"
  end

  test "with receipts switched off, a tool step and an agent's call work and name none", ctx do
    MishkaCmsCore.Agent.Receipts.switch(false)

    run = run!(ctx, tool_step("/off"))
    assert [%StepRun{state: :succeeded, receipt_id: nil}] = step_runs(run, opts(ctx))
    {:ok, view, _html} = live(ctx.conn, @root <> run.id)
    refute has_element?(view, @line)

    asked = agent!(ctx, "The address is sent on.")
    assert [%{"state" => "ran"} = call] = first_turn(ctx).calls
    assert call["receipt"] == nil
    refute call["result"] =~ "receipt"

    {:ok, view, _html} = live(ctx.conn, @root <> asked.id <> "?tab=ai.turns&step=use")
    refute has_element?(view, @call)
  end

  defp agent!(ctx, says) do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)

    AI.expect_call(
      stand_in,
      {:tool_call, "runtime-redirect-create",
       %{"input" => %{"from_path" => "/old", "to" => "/new", "active" => false}}}
    )

    AI.expect_call(stand_in, {:text, says})

    run!(ctx, %{
      "type" => "ai.agent",
      "settings" => %{"prompt" => "Send /old on.", "tools" => [@create], "max_tokens" => 128}
    })
  end

  defp first_turn(ctx) do
    MishkaAutomation.AgentTurn
    |> Ash.Query.sort(turn: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(opts(ctx))
  end
end
