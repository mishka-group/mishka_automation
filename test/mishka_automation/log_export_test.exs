# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LogExportTest do
  @moduledoc """
  The log export (#79, "Export the log"): the request refuses what it cannot make with a plain
  sentence; its `:build` job writes exactly the lines chosen (which events, levels, leaving out
  the text) as CSV, JSON lines or OpenTelemetry; a site's export never holds another site's line,
  for a site admin or a master in one site, while a master on All sites gets every site's with its
  name; the maker's page hears its progress and its end; and only the maker reads it.
  """

  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{LogExport, RunEvent, Topics}
  alias MishkaAutomation.Resources.Changes.MakeLogExport
  alias MishkaAutomation.Run.{Log, LogFile}

  @moduletag :capture_log

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    MishkaAutomation.Test.Work.reset()
  end

  setup ctx do
    ran!(ctx, "Weekly digest")
    ran!(ctx, "Restock shelves", %{"fail_steps" => ["a"]})

    other = create_site!(name: "elsewhere")

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    project = create_project!(%{name: "Shop"}, actor: other_admin, tenant: other.id)
    there = %{site: other, admin: other_admin, project: project}
    ran!(there, "Theirs")

    %{other: there}
  end

  defp draft(name) do
    %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "a", "name" => "a"}],
      "steps" => [
        %{
          "id" => "a",
          "group" => "a",
          "type" => "test.work",
          "name" => "Work a",
          "retry" => %{"max_attempts" => 1, "backoff_seconds" => 1}
        }
      ]
    }
  end

  defp ran!(ctx, name, input \\ %{}) do
    workflow =
      %{project_id: ctx.project.id, draft: draft(name)}
      |> published_workflow!(opts(ctx))

    start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
  end

  defp events(ctx) do
    RunEvent
    |> Ash.Query.sort(seq: :desc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp of_levels(events, levels), do: Enum.filter(events, &(Log.level_of(&1.kind) in levels))

  defp made!(attrs, opts) do
    export = MishkaAutomation.make_log_export!(attrs, opts)
    drain()
    Ash.get!(LogExport, export.id, opts)
  end

  defp body!(export) do
    assert {:ok, %{body: body}} = LogFile.file(export)
    body
  end

  defp jsonl(export),
    do: export |> body!() |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)

  describe "the request" do
    test "refuses an export with no level, with a plain sentence", ctx do
      assert {:error, error} = MishkaAutomation.make_log_export(%{levels: []}, opts(ctx))
      assert Exception.message(error) =~ "Pick at least one level."
      assert [] = Ash.read!(LogExport, opts(ctx))
    end

    test "refuses when no line matches, and keeps no file", ctx do
      assert {:error, error} =
               MishkaAutomation.make_log_export(%{q: "nothing-says-this"}, opts(ctx))

      assert Exception.message(error) =~ "There is nothing to export."
      assert [] = Ash.read!(LogExport, opts(ctx))
    end

    test "keeps the request with the lines it will hold and leaves the file to its job", ctx do
      errors = of_levels(events(ctx), [:error])

      export = MishkaAutomation.make_log_export!(%{levels: [:error], format: :csv}, opts(ctx))

      assert %{state: :making, body: nil} = export
      assert export.count == length(errors)
      assert LogFile.file(export) == :error
    end
  end

  describe "the job writes exactly the chosen lines" do
    test "as CSV, the levels chosen and no message when the text is left out", ctx do
      ref = watch_telemetry([MakeLogExport.made_event()])
      errors = of_levels(events(ctx), [:error])

      export = made!(%{levels: [:error], format: :csv}, opts(ctx))

      assert %{state: :ready, count: count} = export
      assert count == length(errors)
      assert_received {_event, ^ref, %{lines: ^count}, %{format: :csv}}

      assert {:ok, %{filename: "automation-events.csv", content_type: "text/csv", body: body}} =
               LogFile.file(export)

      [header | rows] = String.split(body, "\r\n", trim: true)

      assert header ==
               "when,level,source,kind,workflow,run,step,by,took,trace," <>
                 "model,tokens_in,tokens_out,cost,tool,server,connection,machine,agent"

      assert length(rows) == count
      assert Enum.all?(rows, &(&1 =~ ",error,"))
      refute body =~ "Weekly digest"
    end

    test "as JSON lines, with the message when asked, and every level chosen", ctx do
      all = events(ctx)
      chosen = of_levels(all, [:debug, :warn])

      export =
        made!(%{levels: [:debug, :warn], format: :jsonl, leave_out_text: false}, opts(ctx))

      assert {:ok, %{filename: "automation-events.jsonl"}} = LogFile.file(export)
      lines = jsonl(export)

      assert length(lines) == length(chosen)
      assert Enum.all?(lines, &(&1["level"] in ["debug", "warn"]))
      assert Enum.all?(lines, &is_binary(&1["message"]))
      assert Enum.map(lines, & &1["kind"]) == Enum.map(chosen, & &1.kind)

      run_id = hd(chosen).run_id
      line = Enum.find(lines, &(&1["trace_id"] == String.replace(run_id, "-", "")))
      assert line["span_id"] =~ ~r/\A[0-9a-f]{16}\z/
    end

    test "a line of no run has no run, trace or span, and says the system wrote it", ctx do
      {:ok, _line} =
        MishkaAutomation.Engine.Journal.outside(ctx.site.id, "budget_held", message: "Held")

      export = made!(%{levels: [:warn], format: :jsonl}, opts(ctx))
      line = Enum.find(jsonl(export), &(&1["kind"] == "budget_held"))

      assert {line["by"], line["run"], line["trace_id"], line["span_id"]} ==
               {"system", nil, nil, nil}

      export = made!(%{levels: [:warn], format: :otel}, opts(ctx))
      assert body!(export) =~ ~s("traceId":"")
    end

    test "leaves the text out by default: only names, numbers and ids", ctx do
      export = made!(%{format: :jsonl}, opts(ctx))

      lines = jsonl(export)
      assert lines != []
      refute Enum.any?(lines, &Map.has_key?(&1, "message"))
      assert Enum.all?(lines, &(&1["level"] in ["info", "warn", "error"]))
    end

    test "as OpenTelemetry, with the run's trace id and a span id for each line", ctx do
      errors = of_levels(events(ctx), [:error])

      export = made!(%{levels: [:error], format: :otel}, opts(ctx))

      assert {:ok, %{filename: "automation-events.json", content_type: "application/json"}} =
               LogFile.file(export)

      %{"resourceLogs" => [%{"scopeLogs" => [%{"logRecords" => records}]}]} =
        export |> body!() |> JSON.decode!()

      assert length(records) == length(errors)
      assert Enum.all?(records, &(&1["severityText"] == "ERROR" and &1["severityNumber"] == 17))

      traces = errors |> Enum.map(&String.replace(&1.run_id, "-", "")) |> MapSet.new()
      assert Enum.all?(records, &MapSet.member?(traces, &1["traceId"]))
      assert Enum.all?(records, &(&1["spanId"] =~ ~r/\A[0-9a-f]{16}\z/))
      refute Enum.any?(records, &Map.has_key?(&1, "body"))
    end

    test "the last hour leaves out older lines and the log's filters", ctx do
      all = events(ctx)
      old = List.last(all)
      Ash.Seed.update!(old, %{at: DateTime.add(DateTime.utc_now(), -2, :hour)})

      levels = [:debug, :info, :warn, :error]
      export = made!(%{range: :hour, levels: levels, q: "nothing-says-this"}, opts(ctx))

      assert export.count == length(all) - 1
      assert export.q == nil
      refute Enum.any?(jsonl(export), &(&1["at"] == DateTime.to_iso8601(old.at)))
    end
  end

  describe "one site never holds another's lines" do
    test "a site admin's export holds only their site, and another site's is refused", ctx do
      export = made!(%{levels: [:debug, :info, :warn, :error]}, opts(ctx))

      assert export.count == length(events(ctx))
      refute Enum.any?(jsonl(export), &(&1["workflow"] == "Theirs"))
      refute Enum.any?(jsonl(export), &Map.has_key?(&1, "site"))

      assert {:error, error} =
               MishkaAutomation.make_log_export(%{}, actor: ctx.admin, tenant: ctx.other.site.id)

      assert Exception.message(error) =~ "only the log of your own site"
    end

    test "a master in one site gets that site's lines, on All sites every site's with its name",
         ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      levels = [:debug, :info, :warn, :error]

      one = made!(%{levels: levels}, actor: master, tenant: ctx.site.id)
      assert one.count == length(events(ctx))
      refute Enum.any?(jsonl(one), &(&1["workflow"] == "Theirs"))

      every = made!(%{levels: levels}, actor: master, tenant: nil)
      lines = jsonl(every)

      assert every.count == length(events(ctx)) + length(events(ctx.other))
      assert Enum.any?(lines, &(&1["workflow"] == "Theirs" and &1["site"] == "elsewhere"))
      assert Enum.all?(lines, &is_binary(&1["site"]))
    end
  end

  test "the maker's page hears the file's progress and its end, without its body", ctx do
    export = MishkaAutomation.make_log_export!(%{format: :csv}, opts(ctx))
    [topic] = Topics.log_export(export.id)
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    drain()

    count = export.count

    assert_receive %Phoenix.Socket.Broadcast{event: "progress", payload: %{written: ^count}}

    assert_receive %Phoenix.Socket.Broadcast{event: "build", payload: payload}
    assert %{id: id, state: :ready, count: ^count, format: :csv} = payload
    assert id == export.id
    refute Map.has_key?(payload, :body)
  end

  test "a job whose lines are gone ends failed with no file, and the page hears it", ctx do
    export = MishkaAutomation.make_log_export!(%{}, opts(ctx))
    Ash.Seed.update!(export, %{q: "nothing-says-this"})
    [topic] = Topics.log_export(export.id)
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    drain()

    assert %{state: :failed, count: 0, body: nil} =
             kept = Ash.get!(LogExport, export.id, opts(ctx))

    assert LogFile.file(kept) == :error
    assert_receive %Phoenix.Socket.Broadcast{event: "build", payload: %{state: :failed, count: 0}}
  end

  test "only its maker reads it, a master or a colleague of the site never", ctx do
    export = made!(%{}, opts(ctx))

    colleague =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    master = create_user_with_permissions!(["admin:dashboard:*"])

    assert {:ok, _mine} = MishkaAutomation.get_log_export(export.id, opts(ctx))
    assert {:error, _none} = MishkaAutomation.get_log_export(export.id, opts(ctx, colleague))
    assert {:error, _none} = MishkaAutomation.get_log_export(export.id, opts(ctx, master))
  end
end
