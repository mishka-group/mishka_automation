# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.LogFileTest do
  @moduledoc """
  "Export the log" with the agent receipts (#351): the file holds the receipts the log shows with
  the same filters, in each of the three formats; what a stage expected and saw only when the text
  is kept; never a receipt its maker may not read, and never another site's.
  """

  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.LogExport
  alias MishkaAutomation.Receipts.LogFile, as: ReceiptFile
  alias MishkaAutomation.Run.LogFile
  alias MishkaAutomation.Test.Memory
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaAutomationWeb.Control.Receipts, as: Shown

  @reader ["admin:dashboard:automation:*", "admin:dashboard:agent:receipts"]
  @every [:debug, :info, :warn, :error]

  setup do
    site = create_site!()
    other = create_site!(name: "elsewhere")
    Enum.each([site, other], &Fixture.install!(&1.id))

    %{
      site: site,
      other: other,
      reader: create_user_with_permissions!(@reader, site_id: site.id),
      saved: [
        Fixture.save!(site.id, operation: "blog:post:publish", finished_at: at(30)),
        Fixture.save!(site.id, operation: "shop:order:refund", failed: true, finished_at: at(20)),
        Fixture.save!(site.id,
          operation: "blog:post:archive",
          source: :admin,
          finished_at: at(10)
        )
      ],
      theirs: Fixture.save!(other.id, operation: "blog:post:publish")
    }
  end

  defp at(seconds_ago), do: DateTime.add(DateTime.utc_now(), -seconds_ago, :second)

  defp made!(attrs, opts) do
    export = attrs |> Map.put(:holds, :receipts) |> MishkaAutomation.make_log_export!(opts)
    drain()
    Ash.get!(LogExport, export.id, opts)
  end

  defp mine(ctx), do: [actor: ctx.reader, tenant: ctx.site.id]

  defp body!(export) do
    assert {:ok, %{body: body}} = LogFile.file(export)
    body
  end

  defp jsonl(export),
    do: export |> body!() |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)

  defp ids(receipts), do: Enum.map(receipts, & &1.receipt_id)

  test "JSON lines hold each receipt the log shows, newest first, and where it stopped", ctx do
    export = made!(%{levels: @every}, mine(ctx))
    lines = jsonl(export)

    assert %{state: :ready, count: 3} = export
    assert {:ok, %{filename: "automation-receipts.jsonl"}} = LogFile.file(export)
    assert Enum.map(lines, & &1["id"]) == ctx.saved |> ids() |> Enum.reverse()

    assert %{"level" => "error", "status" => "failed", "stopped_at" => "db_read_back"} =
             failed = Enum.at(lines, 1)

    assert failed["trace"] == failed["id"]
    assert failed["trace_id"] =~ ~r/^[0-9a-f]{32}$/
    assert %{"level" => "info", "stopped_at" => nil} = List.first(lines)
    refute Enum.any?(lines, &Map.has_key?(&1, "site"))
  end

  test "what a stage expected and saw is in the file only when the text is kept", ctx do
    kept = made!(%{leave_out_text: false, levels: [:error]}, mine(ctx))
    left = made!(%{levels: [:error]}, mine(ctx))

    assert [%{"stages" => stages}] = jsonl(kept)
    assert %{"expected" => _, "observed" => _} = List.last(stages)

    assert [%{"stages" => stages}] = jsonl(left)
    assert Enum.map(stages, & &1["name"]) == ["action_committed", "db_read_back"]
    refute Enum.any?(stages, &(Map.has_key?(&1, "expected") or Map.has_key?(&1, "observed")))
  end

  test "CSV has a row for each receipt", ctx do
    export = made!(%{format: :csv, levels: @every}, mine(ctx))
    [header | rows] = export |> body!() |> String.split("\r\n", trim: true)

    assert header ==
             "when,level,receipt,operation,status,source,subject,node,took,stopped_at"

    assert [_verified, failed, _partial] = rows
    assert failed =~ ~r/,error,rcpt_\w+,shop:order:refund,failed,agent,.*,db_read_back$/
  end

  test "OpenTelemetry has a record for each receipt, one trace id for one receipt", ctx do
    otel = fn attrs ->
      made = attrs |> Map.merge(%{format: :otel, levels: [:error]}) |> made!(mine(ctx))
      assert %{"resourceLogs" => [%{"scopeLogs" => [logs]}]} = made |> body!() |> JSON.decode!()
      logs["logRecords"]
    end

    assert [%{"severityText" => "ERROR", "traceId" => trace, "spanId" => span} = left] =
             otel.(%{})

    assert trace =~ ~r/^[0-9a-f]{32}$/
    assert span =~ ~r/^[0-9a-f]{16}$/
    refute Map.has_key?(left, "body")

    assert %{"value" => %{"stringValue" => "db_read_back"}} =
             Enum.find(left["attributes"], &(&1["key"] == "mishka.stopped_at"))

    assert [%{"traceId" => ^trace, "body" => %{"stringValue" => words}}] =
             otel.(%{leave_out_text: false})

    assert words =~ "shop:order:refund"
  end

  test "the filters of the log keep the same receipts in the file as on the page", ctx do
    for filter <- [
          %{op: "blog:post:publish"},
          %{rstatus: "failed"},
          %{rsource: "admin"},
          %{rnode: to_string(node())},
          %{q: "refund"},
          %{receipt_id: ctx.saved |> List.first() |> Map.fetch!(:receipt_id)}
        ] do
      {shown, _more?, _keyset} = Shown.page(ctx.reader, filter, nil, 50)
      export = filter |> Map.put(:levels, @every) |> made!(mine(ctx))

      assert shown != []
      assert Enum.map(jsonl(export), & &1["id"]) == ids(shown)
    end
  end

  test "the last hour holds every receipt of it, whatever the filters say", ctx do
    Fixture.save!(ctx.site.id, finished_at: at(2 * 60 * 60))
    export = made!(%{range: :hour, op: "shop:order:refund", levels: @every}, mine(ctx))

    assert %{count: 3, op: nil} = export
  end

  test "a receipt that came after the request is not in the file", ctx do
    export =
      MishkaAutomation.make_log_export!(%{holds: :receipts, levels: @every}, mine(ctx))

    Fixture.save!(ctx.site.id, finished_at: DateTime.add(DateTime.utc_now(), 5, :second))
    drain()

    assert %{count: 3} = Ash.get!(LogExport, export.id, mine(ctx))
  end

  test "who may not read receipts has nothing to export of them", ctx do
    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    opts = [actor: stranger, tenant: ctx.site.id]

    assert {:error, error} = MishkaAutomation.make_log_export(%{holds: :receipts}, opts)
    assert Exception.message(error) =~ "There is nothing to export."
    assert [] = Ash.read!(LogExport, opts)
  end

  test "a right taken away before the job ran leaves no file", ctx do
    export =
      MishkaAutomation.make_log_export!(%{holds: :receipts, levels: @every}, mine(ctx))

    reader = %{ctx.reader | permissions: []}
    assert {_empty, 0} = LogFile.make(export, reader)
    assert ReceiptFile.count(reader, export) == 0
  end

  test "a master in one site gets its receipts, on All sites every site's with its name", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    one = made!(%{levels: @every}, actor: master, tenant: ctx.site.id)
    assert one.count == 3

    every = made!(%{levels: @every}, actor: master, tenant: nil)
    theirs = Enum.find(jsonl(every), &(&1["id"] == ctx.theirs.receipt_id))
    assert %{"site" => "elsewhere"} = theirs
    assert every.count == 4
  end

  test "the file is read 500 receipts at a time, one query each", ctx do
    export =
      MishkaAutomation.make_log_export!(%{holds: :receipts, levels: @every}, mine(ctx))

    assert {{_body, 3}, sources} =
             Memory.queries_anywhere(fn -> LogFile.make(export, ctx.reader) end)

    assert Enum.count(sources, &(&1 == "mishka_automation_receipts")) == 1
  end
end
