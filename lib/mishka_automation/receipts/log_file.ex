# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.LogFile do
  @moduledoc """
  The file of a `MishkaAutomation.LogExport` that holds receipts (`holds: :receipts`, #351): one
  record for each receipt its maker reads in the Control room's log with the filters the export
  keeps (`args/1`), newest first, 500 at a time, one query each.

  JSON lines are the public receipt (`MishkaAutomation.Receipts.public/1`) with:

  | Field | Holds |
  |---|---|
  | `site` | the receipt's site, only in a file made on All sites |
  | `node` | the node that ran it |
  | `level` | `info`, `warn` or `error`, by its status (`MishkaAutomation.Receipts.Log`) |
  | `stopped_at` | the stage that stopped it, when it is not verified |
  | `trace` | the receipt's id, which opens it in the Control room and on the hub |
  | `trace_id`, `span_id` | 32 and 16 hex digits made of that id, always the same for one receipt |

  CSV has a column for each of `when`, `level`, `receipt`, `operation`, `status`, `source`,
  `subject`, `node`, `took` (milliseconds) and `stopped_at`, and, when the export keeps the text,
  `stages` as JSON. OpenTelemetry has a log record for each receipt, whose `body` is the receipt in
  words when the text is kept.

  "Leave out prompt text and answers" leaves out what each stage expected and saw, and the error.
  """

  alias MishkaAutomation.Receipts
  alias MishkaAutomation.Receipts.{Log, Terminal}
  alias MishkaAutomation.Run.Export
  alias MishkaAutomation.Run.LogFile, as: Written
  alias MishkaAutomationWeb.Control.Receipts, as: Reads

  @fields [
    :since,
    :until,
    :levels,
    :source,
    :q,
    :by,
    :run_id,
    :workflow_id,
    :project_id,
    :started_by,
    :receipt_id,
    :op,
    :rstatus,
    :rsource,
    :rnode
  ]
  @text ["expected", "observed"]

  @doc "The arguments of the receipts' log read (`MishkaAutomation.Receipts.Log.filter/2`) that `export` keeps."
  @spec args(map()) :: map()
  def args(export), do: Written.kept(export, @fields)

  @doc "How many receipts the file of `export` will hold for `reader`. One query."
  @spec count(map(), map()) :: non_neg_integer()
  def count(reader, export), do: Reads.total(reader, args(export))

  @doc "The file of `export` for `reader`, as `MishkaAutomation.Run.LogFile.make/3` answers it."
  @spec make(MishkaAutomation.LogExport.t(), map(), (non_neg_integer() -> term())) ::
          {binary(), non_neg_integer()}
  def make(export, reader, progress) do
    args = args(export)
    every_site? = is_nil(reader.site_id)
    loads = if every_site?, do: [site: [:name]], else: []

    {receipts, count} =
      Written.gather(&Reads.page(reader, args, &1, &2, loads), progress)

    lines = Enum.map(receipts, &line(&1, every_site?, not export.leave_out_text))
    {write(export.format, lines, every_site?, not export.leave_out_text), count}
  end

  # A receipt as the three formats read it.
  defp line(receipt, every_site?, text?) do
    public = receipt |> Receipts.public() |> told(text?)
    <<trace::binary-size(16), span::binary-size(8), _rest::binary>> = digest(receipt.receipt_id)

    public
    |> Map.merge(%{
      "node" => receipt.node,
      "level" => to_string(Log.level_of(receipt.status)),
      "stopped_at" => stopped_at(receipt),
      "trace" => receipt.receipt_id,
      "trace_id" => Base.encode16(trace, case: :lower),
      "span_id" => Base.encode16(span, case: :lower)
    })
    |> Written.put_if(every_site?, "site", Written.site_name(receipt))
  end

  defp digest(id), do: :crypto.hash(:sha256, id)

  defp told(public, true), do: public

  defp told(public, false) do
    public
    |> Map.delete("error")
    |> Map.update!("stages", fn stages -> Enum.map(stages, &Map.drop(&1, @text)) end)
  end

  defp stopped_at(%{status: :verified}), do: nil

  defp stopped_at(receipt) do
    case Receipts.stopped_at(receipt.stages, receipt.required) do
      nil -> nil
      stage -> stage["name"]
    end
  end

  defp write(:jsonl, lines, _every_site?, _text?),
    do: Enum.map_join(lines, &[JSON.encode!(&1), "\n"])

  defp write(:csv, lines, every_site?, text?) do
    header =
      if(every_site?, do: ["site"], else: []) ++
        ~w(when level receipt operation status source subject node took stopped_at) ++
        if(text?, do: ["stages"], else: [])

    Export.csv(header, Enum.map(lines, &row(&1, every_site?, text?)))
  end

  defp write(:otel, lines, _every_site?, text?),
    do: lines |> Enum.map(&otel(&1, text?)) |> Written.otel_document()

  defp row(line, every_site?, text?) do
    if(every_site?, do: [line["site"]], else: []) ++
      [
        line["finished_at"],
        line["level"],
        line["id"],
        line["operation"],
        line["status"],
        line["source"],
        line["subject_id"],
        line["node"],
        took(line),
        line["stopped_at"]
      ] ++ if(text?, do: [JSON.encode!(line["stages"])], else: [])
  end

  defp otel(line, text?) do
    {:ok, at, _offset} = DateTime.from_iso8601(line["finished_at"])

    attributes = [
      Written.text("event.name", "receipt"),
      Written.text("mishka.source", "receipt"),
      Written.text("mishka.receipt", line["id"]),
      Written.text("mishka.operation", line["operation"]),
      Written.text("mishka.status", line["status"]),
      Written.text("mishka.by", line["source"]),
      Written.text("mishka.subject", line["subject_id"]),
      Written.text("mishka.node", line["node"]),
      Written.integer("mishka.took_ms", took(line)),
      Written.text("mishka.stopped_at", line["stopped_at"]),
      Written.text("mishka.site", line["site"])
    ]

    at
    |> Written.otel_record(String.to_existing_atom(line["level"]), attributes, %{
      trace: line["trace_id"],
      span: line["span_id"]
    })
    |> Written.put_if(text?, "body", %{"stringValue" => Terminal.words(line)})
  end

  defp took(%{"elapsed_us" => us}) when is_integer(us), do: round(us / 1_000)
  defp took(_line), do: nil
end
