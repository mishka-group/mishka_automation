# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunExportTest do
  @moduledoc """
  The runs export (#29): a file with one line per run and the chosen columns, made at once for
  today and in the background for 7 and 30 days, with "Your export is ready" in the bell; a site's
  admin never exports another site's run; it is swept after 7 days; and another extension adds a
  column group.
  """
  # One test registers a plugin on a global event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend, only: [usage!: 2]

  require Ash.Query

  alias MishkaAutomation.RunExport
  alias MishkaCmsCore.Notify.Notification

  @draft %{
    "meta" => %{"name" => "Weekly digest"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait a bit",
        "settings" => %{"seconds" => 5}
      }
    ]
  }

  setup do
    ctx = site_with_runs("site")
    Map.put(ctx, :other, site_with_runs("shop"))
  end

  defp site_with_runs(name) do
    site = create_site!(name: name)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Content"}, opts)

    workflow =
      %{project_id: project.id, draft: @draft}
      |> published_workflow!(opts)

    runs =
      for label <- ["=SUM(A1)", "Telegram"] do
        %{workflow_id: workflow.id}
        |> start_run!(opts)
        |> Ash.Seed.update!(%{
          state: :succeeded,
          started_by_kind: :webhook,
          started_by_label: label,
          data: %{"ok" => 1}
        })
      end

    %{site: site, admin: admin, opts: opts, runs: runs}
  end

  defp lines(body), do: body |> String.split("\r\n", trim: true)

  test "today's file is made at once, one line per run and the chosen columns", ctx do
    export =
      MishkaAutomation.make_run_export!(%{range: :today, columns: ["started_by", "io"]}, ctx.opts)

    assert %{state: :ready, count: 2} = export
    [header | rows] = lines(export.body)

    assert header ==
             "run,workflow,project,state,started_at,finished_at,time,started_by,started_by_kind,input,output"

    assert [_one, _two] = rows
    assert Enum.all?(rows, &String.contains?(&1, "Weekly digest,Content,ok"))
    assert export.body =~ ~s("{""ok"":1}")
  end

  test "it says what each run cost, and the calls whose price is not known; it is on from the start",
       ctx do
    [run | _more] = ctx.runs
    usage!(ctx.site, run_id: run.id, cost: "0.034")
    usage!(ctx.site, run_id: run.id, cost: "0", cost_from: :none)

    export = MishkaAutomation.make_run_export!(%{range: :today}, ctx.opts)
    assert ["run,workflow," <> named | rows] = lines(export.body)
    assert String.ends_with?(named, ",cost,model_calls,unpriced_calls")
    assert ["0.034,2,1", "0,0,0"] = rows |> Enum.map(&last_three/1) |> Enum.sort(:desc)

    assert {"Cost", "cost"} in MishkaAutomation.Run.Export.options()
  end

  defp last_three(line), do: line |> String.split(",") |> Enum.slice(-3..-1//1) |> Enum.join(",")

  test "the file hides a value under a secret's name", ctx do
    [run | _more] = ctx.runs
    Ash.Seed.update!(run, %{input: %{"token" => "t0k"}, data: %{"api_key" => "sk-1"}})
    export = MishkaAutomation.make_run_export!(%{range: :today, columns: ["io"]}, ctx.opts)

    refute export.body =~ "t0k"
    refute export.body =~ "sk-1"
    assert export.body =~ "[hidden]"
  end

  test "a cell a spreadsheet would run as a formula is written as text", ctx do
    export =
      MishkaAutomation.make_run_export!(
        %{range: :today, columns: ["started_by"], format: :csv},
        ctx.opts
      )

    refute export.body =~ ",=SUM"
    assert export.body =~ "'=SUM(A1)"
  end

  test "JSON lines hold one object per run", ctx do
    export = MishkaAutomation.make_run_export!(%{range: :today, format: :jsonl}, ctx.opts)
    objects = export.body |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)

    assert [%{"workflow" => "Weekly digest", "steps_total" => _}, _second] = objects
  end

  test "a site's admin never exports another site's run", ctx do
    export = MishkaAutomation.make_run_export!(%{range: :today}, ctx.opts)
    assert export.count == 2
    refute export.body =~ "shop"

    assert {:error, %Ash.Error.Invalid{}} =
             MishkaAutomation.make_run_export(%{range: :today},
               actor: ctx.admin,
               tenant: ctx.other.site.id
             )
  end

  test "today's file tells the bell too, with its link", ctx do
    export = MishkaAutomation.make_run_export!(%{range: :today}, ctx.opts)

    assert [%{title: "Your export is ready", link: link} = notice] =
             Notification
             |> Ash.Query.filter(user_id == ^ctx.admin.id)
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    assert link == MishkaAutomationWeb.Routes.export_path(export.id)
    assert MishkaCmsCore.Notify.download?(notice)
  end

  test "today's file reads the same few queries for many runs as for few", ctx do
    {%{count: 2}, few} =
      queries(fn ->
        MishkaAutomation.make_run_export!(
          %{range: :today, columns: ["steps", "cost", "started_by"]},
          ctx.opts
        )
      end)

    workflow_id = hd(ctx.runs).workflow_id
    for _ <- 1..6, do: start_run!(%{workflow_id: workflow_id}, ctx.opts)

    {%{count: 8}, many} =
      queries(fn ->
        MishkaAutomation.make_run_export!(
          %{range: :today, columns: ["steps", "cost", "started_by"]},
          ctx.opts
        )
      end)

    assert length(many) == length(few)
    assert length(many) <= 12
  end

  for {range, days} <- [week: 7, month: 30] do
    test "#{days} days are made in the background and the bell says the export is ready", ctx do
      ref =
        watch_telemetry([
          MishkaAutomation.Resources.Changes.MakeExport.made_event()
        ])

      export = MishkaAutomation.make_run_export!(%{range: unquote(range)}, ctx.opts)
      assert %{state: :making, body: nil} = export

      assert %{success: 1} = Oban.drain_queue(queue: :automation)

      assert_received {[:mishka_cms, :automation_export, :made], ^ref, %{runs: 2},
                       %{range: unquote(range)}}

      assert %{state: :ready, count: 2} = Ash.get!(RunExport, export.id, ctx.opts)

      assert [%{title: "Your export is ready", link: link} = notice] =
               Notification
               |> Ash.Query.filter(user_id == ^ctx.admin.id)
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)

      assert link == MishkaAutomationWeb.Routes.export_path(export.id)
      assert MishkaCmsCore.Notify.download?(notice), "the bell's link is not a file download"
    end
  end

  for {range, days} <- [week: 7, month: 30] do
    test "#{days} days with no run keep no file, and the bell says there were no runs", ctx do
      ref = watch_telemetry([MishkaAutomation.Resources.Changes.MakeExport.made_event()])

      MishkaAutomation.Run
      |> Ash.read!(ctx.opts)
      |> Enum.each(
        &Ash.Seed.update!(&1, %{inserted_at: DateTime.add(DateTime.utc_now(), -40, :day)})
      )

      export = MishkaAutomation.make_run_export!(%{range: unquote(range)}, ctx.opts)

      AshOban.Test.schedule_and_run_triggers({RunExport, :build}, with_recursion: true)

      assert %{state: :failed, count: 0, body: nil} =
               kept = Ash.get!(RunExport, export.id, ctx.opts)

      assert MishkaAutomation.Run.Export.file(kept) == :error
      refute_received {[:mishka_cms, :automation_export, :made], ^ref, _measurements, _meta}

      assert [%{title: "Your export has no runs", body: body, link: nil}] =
               Notification
               |> Ash.Query.filter(user_id == ^ctx.admin.id)
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)

      assert body == "There were no runs in those #{unquote(days)} days, so there is no file."

      AshOban.Test.schedule_and_run_triggers({RunExport, :build}, with_recursion: true)
      assert [_one] = Ash.read!(Notification, authorize?: false, tenant: ctx.site.id)
    end
  end

  test "only a made export gives its file, named for its range and day", ctx do
    made = MishkaAutomation.make_run_export!(%{range: :today}, ctx.opts)
    making = MishkaAutomation.make_run_export!(%{range: :month}, ctx.opts)

    assert {:ok, %{body: body, filename: "runs-today-" <> _day, content_type: "text/csv"}} =
             MishkaAutomation.Run.Export.file(made)

    assert body == made.body
    assert MishkaAutomation.Run.Export.file(making) == :error
  end

  test "a file is swept after 7 days", ctx do
    kept = MishkaAutomation.make_run_export!(%{range: :today}, ctx.opts)
    old = MishkaAutomation.make_run_export!(%{range: :today}, ctx.opts)
    Ash.Seed.update!(old, %{expires_at: DateTime.add(DateTime.utc_now(), -1, :minute)})

    AshOban.Test.schedule_and_run_triggers({RunExport, :sweep}, with_recursion: true)

    assert [%{id: id}] = Ash.read!(RunExport, ctx.opts)
    assert id == kept.id
  end

  test "another extension adds a column group", ctx do
    :ok = plug_in(MishkaAutomation.Run.Export.event(), MishkaAutomation.Test.Hooks.ExportColumns)

    assert {"Label", "test.label"} in MishkaAutomation.Run.Export.options()

    export =
      MishkaAutomation.make_run_export!(%{range: :today, columns: ["test.label"]}, ctx.opts)

    [header | _rows] = lines(export.body)

    assert String.ends_with?(header, ",label")
    assert export.body =~ "Telegram"
  end
end
