# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WorkflowLanesTest do
  use MishkaAutomation.Test.Case, async: true

  require Ash.Query

  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Page.Lanes

  @draft %{
    "triggers" => [%{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait a bit",
        "settings" => %{"seconds" => 5}
      },
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Approve it",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }
    ],
    "groups" => [%{"key" => "main", "name" => "Main"}]
  }

  setup :automation_site

  defp workflow(ctx, name, publish? \\ true) do
    draft = Map.put(@draft, "meta", %{"name" => name})

    workflow =
      create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

    if publish?, do: MishkaAutomation.publish_workflow!(workflow, opts(ctx)), else: workflow
  end

  defp run(ctx, workflow, state, extra \\ %{}) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    Ash.Seed.update!(run, Map.merge(%{state: state}, extra))
  end

  defp wait(ctx, run, step_id, kind) do
    Ash.Seed.seed!(MishkaAutomation.Wait, %{
      run_id: run.id,
      site_id: ctx.site.id,
      step_id: step_id,
      kind: kind
    })
  end

  defp lanes(ctx, args \\ %{}) do
    Workflow
    |> Ash.Query.for_read(:lanes, args, opts(ctx))
    |> Ash.Query.load([
      :shown_state,
      :trigger_kind,
      :step_count,
      :well_share,
      :run_count,
      latest_run: [:current_step_name],
      recent_runs: []
    ])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!()
    |> Map.new(&{&1.name, &1})
  end

  test "a workflow shows the state of its newest run, and its own when it runs nothing", ctx do
    draft = workflow(ctx, "Draft", false)
    healthy = workflow(ctx, "Healthy")
    failing = workflow(ctx, "Failing")
    waiting = workflow(ctx, "Waiting")
    running = workflow(ctx, "Running")
    timer = workflow(ctx, "Timer")
    paused = workflow(ctx, "Paused")

    run(ctx, healthy, :failed)
    run(ctx, healthy, :succeeded)
    run(ctx, failing, :succeeded)
    run(ctx, failing, :failed, %{current_step_id: "ask"})
    asking = run(ctx, waiting, :waiting, %{current_step_id: "ask", steps_done: 1})
    wait(ctx, asking, "ask", :decision)
    run(ctx, running, :queued)
    resting = run(ctx, timer, :waiting, %{current_step_id: "wait"})
    wait(ctx, resting, "wait", :timer)
    MishkaAutomation.pause_workflow!(paused, opts(ctx))

    rows = lanes(ctx)

    assert rows["Draft"].shown_state == :draft
    assert rows["Healthy"].shown_state == :healthy
    assert rows["Failing"].shown_state == :failing
    assert rows["Waiting"].shown_state == :waiting
    assert rows["Running"].shown_state == :running
    assert rows["Timer"].shown_state == :running
    assert rows["Paused"].shown_state == :paused
    assert draft.id == rows["Draft"].id

    assert rows["Failing"].latest_run.current_step_name == "Approve it"
    assert rows["Waiting"].latest_run.steps_done == 1
    assert rows["Healthy"].well_share == 0.5
    assert rows["Draft"].well_share == nil
    assert [%{state: :succeeded}, %{state: :failed}] = rows["Healthy"].recent_runs
    assert rows["Healthy"].run_count == 2
  end

  test "how it starts and its steps come from the live version, or the draft before it", ctx do
    workflow(ctx, "Live")
    workflow(ctx, "Draft", false)
    rows = lanes(ctx)

    assert rows["Live"].trigger_kind == "schedule"
    assert rows["Live"].step_count == 2
    assert rows["Draft"].trigger_kind == "schedule"
    assert rows["Draft"].step_count == 2
  end

  describe "when it was last changed" do
    # What the engine writes on a workflow by itself, with what each takes: `updated_at` stays.
    @engine [
      keep_unpublished: %{},
      set_candidate: %{},
      skip_runs: %{name: "Shop", count: 1},
      stop_skipping: %{},
      start_waiting: %{},
      end_archived: %{},
      turning_away: %{},
      turned_away_over: %{},
      too_old_told: %{on: ~D[2026-01-01]},
      wait_for: %{needs: ["shop"]},
      needs_back: %{needs: ["shop"]},
      cannot_read: %{why: "A step is gone."},
      reads_again: %{},
      drop_level: %{},
      drop_for_checks: %{checks: ["tone"], evidence: %{"held_runs" => [%{"number" => 7}]}},
      drop_for_failures: %{failed: 3}
    ]

    # What a person or an agent changes: `updated_at` moves.
    @person [
      :save_draft,
      :master_save_draft,
      :publish,
      :master_publish,
      :go_live,
      :master_go_live,
      :restore,
      :master_restore,
      :pause,
      :master_pause,
      :resume,
      :master_resume,
      :unarchive,
      :master_unarchive,
      :move,
      :master_move,
      :hand_over,
      :update_settings,
      :master_update_settings,
      :keep_for_bot,
      :keep_template,
      :master_keep_template,
      :control_memory,
      :master_control_memory,
      :lower_level,
      :master_lower_level,
      :ask_level,
      :master_ask_level,
      :raise_level,
      :master_raise_level,
      :undo_raise,
      :master_undo_raise,
      :set_trust_rule,
      :master_set_trust_rule
    ]

    test "every update action is a person's or the engine's" do
      updates = for %{type: :update, name: name} <- Ash.Resource.Info.actions(Workflow), do: name

      assert updates -- (@person ++ Keyword.keys(@engine)) == [],
             "Say in this test whether a person or the engine calls it, and add an engine's to " <>
               "@engine_writes in MishkaAutomation.Workflow, so that it leaves updated_at."

      assert (@person ++ Keyword.keys(@engine)) -- updates == []

      assert [%{where: [{_action_is, action: kept}]}] =
               for(
                 %{change: {Ash.Resource.Change.Atomic, [attribute: :updated_at] ++ _expr}} =
                   change <-
                   Ash.Resource.Info.changes(Workflow),
                 do: change
               )

      assert Enum.sort(kept) == @engine |> Keyword.keys() |> Enum.sort()
    end

    for {action, input} <- @engine do
      test "stays at #{action}", ctx do
        workflow = ready_for(ctx |> workflow("Restock") |> stale(), unquote(action))
        input = with_connection(ctx, unquote(action), unquote(Macro.escape(input)))

        written =
          workflow
          |> Ash.Changeset.for_update(unquote(action), input,
            tenant: ctx.site.id,
            authorize?: false
          )
          |> Ash.update!()

        assert written.updated_at == workflow.updated_at
        assert Ash.get!(Workflow, workflow.id, opts(ctx)).updated_at == workflow.updated_at
      end
    end

    test "stays when it runs, and moves when a person changes it", ctx do
      workflow = ctx |> workflow("Restock") |> stale()
      run(ctx, workflow, :failed)

      assert %{updated_at: at} = read = Ash.get!(Workflow, workflow.id, opts(ctx))
      assert at == workflow.updated_at

      for change <- [
            &MishkaAutomation.update_workflow_settings!(
              &1,
              %{name: "Restock shelves"},
              opts(ctx)
            ),
            &MishkaAutomation.pause_workflow!(&1, opts(ctx))
          ] do
        assert DateTime.after?(change.(read).updated_at, at)
      end
    end

    defp stale(workflow),
      do: Ash.Seed.update!(workflow, %{updated_at: ~U[2026-01-01 10:00:00.000000Z]})

    defp with_connection(ctx, :skip_runs, input) do
      connection =
        MishkaAutomation.create_connection!(
          %{
            name: "Shop",
            kind: "bearer",
            base_url: "https://93.184.215.14",
            secret: "made-up-secret"
          },
          opts(ctx)
        )

      Map.put(input, :connection_id, connection.id)
    end

    defp with_connection(_ctx, _action, input), do: input

    # What each needs to find before it writes.
    defp ready_for(workflow, :keep_unpublished),
      do: Ash.Seed.update!(workflow, %{unpublished: nil})

    defp ready_for(workflow, :turned_away_over),
      do: Ash.Seed.update!(workflow, %{turning_away_since: DateTime.utc_now()})

    defp ready_for(workflow, :reads_again),
      do: Ash.Seed.update!(workflow, %{unreadable_since: DateTime.utc_now()})

    defp ready_for(workflow, :end_archived),
      do: Ash.Seed.update!(workflow, %{state: :archived, archived_at: DateTime.utc_now()})

    defp ready_for(workflow, action)
         when action in [:drop_level, :drop_for_checks, :drop_for_failures],
         do: Ash.Seed.update!(workflow, %{level: 3, level_until: DateTime.utc_now()})

    defp ready_for(workflow, _action), do: workflow
  end

  test "each order reads every workflow once over its pages, ties included", ctx do
    ids = for n <- 1..9, do: workflow(ctx, "Same #{rem(n, 3)}", false).id
    same = DateTime.utc_now()

    for id <- ids do
      Workflow
      |> Ash.get!(id, opts(ctx))
      |> Ash.Seed.update!(%{inserted_at: same, updated_at: same})
    end

    for by <- Lanes.orders(true), order <- Enum.uniq([{by, :asc}, Lanes.turned({by, :asc})]) do
      read =
        for page <- 0..4 do
          Workflow
          |> Ash.Query.for_read(:lanes, %{}, opts(ctx))
          |> Ash.Query.sort(Lanes.sort(order))
          |> Ash.read!(page: [limit: 2, offset: page * 2])
          |> Map.fetch!(:results)
          |> Enum.map(& &1.id)
        end

      assert {order, read |> List.flatten() |> Enum.sort()} == {order, Enum.sort(ids)}
    end
  end

  test "at most the last 20 runs come with a workflow", ctx do
    workflow = workflow(ctx, "Busy")
    for _ <- 1..22, do: run(ctx, workflow, :succeeded)

    assert length(lanes(ctx)["Busy"].recent_runs) == 20
  end

  test "the Board's read keeps the newest few of each column", ctx do
    for n <- 1..3, do: run(ctx, workflow(ctx, "Failing #{n}"), :failed)
    for n <- 1..2, do: workflow(ctx, "Draft #{n}", false)
    workflow(ctx, "Healthy")

    names = ctx |> lanes(%{per_state: 2}) |> Map.keys() |> Enum.sort()
    assert names == ["Draft 1", "Draft 2", "Failing 2", "Failing 3", "Healthy"]
  end

  test "a master reads every site's workflows with their runs, and a site user cannot", ctx do
    healthy = workflow(ctx, "Here")
    run(ctx, healthy, :succeeded)
    master = create_user_with_permissions!(["admin:dashboard:*"])

    other = create_site!()

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    project =
      create_project!(%{name: "Ops"}, actor: other_admin, tenant: other.id)

    create_workflow!(%{project_id: project.id, name: "There"},
      actor: other_admin,
      tenant: other.id
    )

    rows =
      Workflow
      |> Ash.Query.for_read(:master_list, %{}, actor: master)
      |> Ash.Query.filter(site_id in ^[ctx.site.id, other.id])
      |> Ash.Query.load([:shown_state, :site, latest_run: [:current_step_name]])
      |> Ash.read!()
      |> Map.new(&{&1.name, &1})

    assert rows["Here"].shown_state == :healthy
    assert rows["Here"].latest_run.state == :succeeded
    assert rows["There"].site.id == other.id

    assert {:error, _} =
             Workflow
             |> Ash.Query.for_read(:master_list, %{}, actor: ctx.admin)
             |> Ash.read()
  end
end
