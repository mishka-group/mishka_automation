# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.LogFile do
  @moduledoc """
  The file of a `MishkaAutomation.LogExport`: one record for each line of the Control room's log
  its maker reads, kept as the export keeps it (`args/1`), newest first. The lines are read as
  the maker reads them in the log (`MishkaAutomationWeb.Control.Page.log/5`, a page of 500 at a
  time, one query each), and each says what its row and its details say:

  | Field | Holds |
  |---|---|
  | `site` | the line's site, only in a file made on All sites |
  | `when` (`at` in JSON) | when it was written, ISO 8601 |
  | `level` | `debug`, `info`, `warn` or `error` |
  | `source` | `run`, `step`, `decision`, `system`, ... |
  | `kind` | what the line is (`run_started`, `step_failed`, ...) |
  | `workflow` | its workflow's name |
  | `run` | its run's number in its site, empty for a line of no run |
  | `step` | its step's id, empty for a run's line |
  | `message` | the sentence the log shows, only when the export keeps the text |
  | `by` | `engine`, `person`, `agent` or `system` (`MishkaAutomation.Run.Log.by_of/1`) |
  | `took` | how long the step took, in milliseconds, when it says |
  | `trace` | the run's trace id as the page shows it (`tr-` and the end of its id) |
  | `model`, `tokens_in`, `tokens_out`, `cost` | the model a model's line asked, and what the call took |
  | `tool`, `server` | the tool a tool's line called and the server it is on |
  | `connection`, `machine`, `agent` | what a line of a connection or of a coding agent is about |

  JSON lines add `trace_id` (the run's id as 32 hex digits) and `span_id` (16 hex digits: the
  step run's for a step's line, the run's own for a run's line). OpenTelemetry writes one OTLP
  JSON logs document (`resourceLogs`) whose records carry the same `traceId` and `spanId`, the
  level as `severityNumber` and `severityText`, the line's fields as attributes and, when the text
  is kept, its message as `body`.

  An export of receipts (`holds: :receipts`) is written by `MishkaAutomation.Receipts.LogFile`, which
  shares the reading in pages, the OTLP document and the names of the file with this module.

  Of a line's `meta` only those names and numbers are written (`@facts`), so nothing a step keeps leaves. CSV cells are written as a
  runs file's are (`MishkaAutomation.Run.Export.csv/2`).
  """

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Receipts.Log, as: ReceiptLog
  alias MishkaAutomation.Receipts.LogFile, as: ReceiptFile
  alias MishkaAutomation.Run.{Export, Log}
  alias MishkaAutomation.{RunEvent, Scope}
  alias MishkaAutomationWeb.Control.Page
  alias MishkaCmsCore.Accounts.AdminSite

  @kept_days 7
  @batch 500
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
    :started_by
  ]
  @facts ~w(model tokens_in tokens_out cost tool server connection machine agent)
  @severity %{debug: {5, "DEBUG"}, info: {9, "INFO"}, warn: {13, "WARN"}, error: {17, "ERROR"}}
  @files %{
    csv: {"csv", "text/csv"},
    jsonl: {"jsonl", "application/x-ndjson"},
    otel: {"json", "application/json"}
  }

  @doc """
  The file of a written `export`, for the core's `MishkaCmsCoreWeb.DownloadController` (the route
  in `MishkaAutomationWeb.Routes`): its body, `automation-events.<csv|jsonl|json>`
  (`automation-receipts` for receipts) and its type.
  """
  @spec file(MishkaAutomation.LogExport.t()) ::
          {:ok, %{body: binary(), filename: String.t(), content_type: String.t()}} | :error
  def file(%MishkaAutomation.LogExport{state: :ready, body: body} = export)
      when is_binary(body) do
    {_extension, type} = Map.fetch!(@files, export.format)
    {:ok, %{body: body, filename: file_name(export), content_type: type}}
  end

  def file(_export), do: :error

  @doc "The name of the file of `export`: `automation-events.csv`, `automation-receipts.jsonl`."
  @spec file_name(%{:holds => atom(), :format => atom(), optional(atom()) => term()}) ::
          String.t()
  def file_name(%{holds: holds, format: format}) do
    {extension, _type} = Map.fetch!(@files, format)
    named = if holds == :receipts, do: "automation-receipts.", else: "automation-events."
    named <> extension
  end

  @doc "When a file made now is deleted: in 7 days."
  @spec expires_at() :: DateTime.t()
  def expires_at, do: DateTime.add(DateTime.utc_now(), @kept_days, :day)

  @doc "The arguments of the log's read (`MishkaAutomation.Run.Log.filter/2`) that `export` keeps."
  @spec args(map()) :: map()
  def args(export), do: kept(export, @fields)

  @doc false
  def kept(export, fields) do
    export
    |> Map.take(fields)
    |> Map.put(:site_id, export.event_site_id)
    |> Enum.reject(fn {_key, value} -> value in [nil, []] end)
    |> Map.new()
  end

  @doc """
  Who reads the lines of an export of the site `site_id` for `maker`: a master as the admin of
  that site (`MishkaCmsCore.Accounts.AdminSite.acting/2`), so a master's export of one site never
  holds another's; anyone else, and a master on All sites (`site_id` nil), as they are.
  """
  @spec reader(map(), String.t() | nil) :: map()
  def reader(%{site_id: nil} = maker, site_id) when is_binary(site_id),
    do: AdminSite.acting(maker, site_id)

  def reader(maker, _site_id), do: maker

  @doc """
  How many lines `export` will hold for `reader`, as the log's page reads them (`:log`, or
  `:master_log` for a master on All sites). One query; none for the lines of runs while a filter
  only receipts have is on, for the log shows no line of a run then.
  """
  @spec count(map(), map()) :: non_neg_integer()
  def count(reader, %{holds: :receipts} = export), do: ReceiptFile.count(reader, export)

  def count(reader, export) do
    case ReceiptLog.runs_shown?(ReceiptFile.args(export)) do
      true -> count_lines(reader, args(export))
      false -> 0
    end
  end

  defp count_lines(reader, args) do
    action = if Scope.master?(reader), do: :master_log, else: :log

    RunEvent
    |> Ash.Query.for_read(action, args, Reads.reader(reader))
    |> Ash.count(Reads.reader(reader))
    |> case do
      {:ok, count} -> count
      {:error, _error} -> 0
    end
  end

  @doc """
  The file of `export` for `reader` (`reader/2`): `{body, count}`. `progress` is called with the
  lines read so far after each page of 500.
  """
  @spec make(MishkaAutomation.LogExport.t(), map(), (non_neg_integer() -> term())) ::
          {binary(), non_neg_integer()}
  def make(export, reader, progress \\ fn _written -> :ok end)

  def make(%{holds: :receipts} = export, reader, progress),
    do: ReceiptFile.make(export, reader, progress)

  def make(export, reader, progress) do
    args = args(export)
    every_site? = is_nil(reader.site_id)
    loads = if every_site?, do: [site: [:name]], else: []

    {events, count} = gather(&Page.log(reader, args, &1, &2, loads), progress)
    text? = not export.leave_out_text

    {write(export.format, events, every_site?, text?), count}
  end

  @doc false
  # Every row of a read in pages, `read` given the last keyset and how many a page has.
  def gather(read, progress) do
    {pages, count} =
      {:start, nil}
      |> Stream.unfold(fn
        nil ->
          nil

        {_step, keyset} ->
          {lines, more?, last} = read.(keyset, @batch)
          {lines, if(more?, do: {:next, last})}
      end)
      |> Enum.reduce({[], 0}, fn lines, {pages, written} ->
        written = written + length(lines)
        progress.(written)
        {[lines | pages], written}
      end)

    {pages |> Enum.reverse() |> Enum.concat(), count}
  end

  defp write(:csv, events, every_site?, text?) do
    header =
      ~w(when level source kind workflow run step) ++
        if(text?, do: ["message"], else: []) ++ ~w(by took trace) ++ @facts

    header = if every_site?, do: ["site" | header], else: header
    Export.csv(header, Enum.map(events, &row(&1, every_site?, text?)))
  end

  defp write(:jsonl, events, every_site?, text?),
    do: Enum.map_join(events, &[JSON.encode!(record(&1, every_site?, text?)), "\n"])

  defp write(:otel, events, every_site?, text?),
    do: events |> Enum.map(&otel(&1, every_site?, text?)) |> otel_document()

  @doc false
  def otel_document(records) do
    JSON.encode!(%{
      "resourceLogs" => [
        %{
          "resource" => %{"attributes" => [text("service.name", "mishka_automation")]},
          "scopeLogs" => [
            %{
              "scope" => %{"name" => "mishka_automation"},
              "logRecords" => records
            }
          ]
        }
      ]
    })
  end

  defp row(event, every_site?, text?) do
    own =
      [
        event.at,
        event.level,
        Log.source_of(event.kind),
        event.kind,
        event.workflow_name,
        event.run_number,
        event.step_id
      ] ++
        if(text?, do: [event.message], else: []) ++
        [by(event), took(event.meta), Log.trace_id(event.run_id)] ++
        Enum.map(@facts, &fact(event, &1))

    if every_site?, do: [site_name(event) | own], else: own
  end

  defp record(event, every_site?, text?) do
    %{
      "at" => DateTime.to_iso8601(event.at),
      "level" => to_string(event.level),
      "source" => to_string(Log.source_of(event.kind)),
      "kind" => event.kind,
      "workflow" => event.workflow_name,
      "run" => event.run_number,
      "step" => event.step_id,
      "by" => by(event),
      "took" => took(event.meta),
      "trace" => Log.trace_id(event.run_id),
      "trace_id" => hex(event.run_id),
      "span_id" => span_id(event)
    }
    |> Map.merge(for key <- @facts, value = fact(event, key), into: %{}, do: {key, value})
    |> put_if(text?, "message", event.message)
    |> put_if(every_site?, "site", site_name(event))
  end

  defp otel(event, every_site?, text?) do
    facts = for key <- @facts, do: attribute("mishka." <> key, fact(event, key))

    attributes = [
      text("event.name", event.kind),
      text("mishka.source", to_string(Log.source_of(event.kind))),
      text("mishka.workflow", event.workflow_name),
      integer("mishka.run", event.run_number),
      text("mishka.step", event.step_id),
      text("mishka.by", by(event)),
      integer("mishka.took_ms", took(event.meta)),
      if(every_site?, do: text("mishka.site", site_name(event)))
      | facts
    ]

    event.at
    |> otel_record(event.level, attributes, %{trace: hex(event.run_id), span: span_id(event)})
    |> put_if(text?, "body", %{"stringValue" => event.message})
  end

  @doc false
  def otel_record(at, level, attributes, %{trace: trace, span: span}) do
    {number, word} = Map.fetch!(@severity, level)
    time = at |> DateTime.to_unix(:nanosecond) |> Integer.to_string()

    %{
      "timeUnixNano" => time,
      "observedTimeUnixNano" => time,
      "severityNumber" => number,
      "severityText" => word,
      "traceId" => trace || "",
      "spanId" => span || "",
      "attributes" => Enum.reject(attributes, &is_nil/1)
    }
  end

  @doc false
  def text(_key, nil), do: nil
  def text(key, value), do: %{"key" => key, "value" => %{"stringValue" => to_string(value)}}

  @doc false
  def integer(_key, nil), do: nil

  def integer(key, value),
    do: %{"key" => key, "value" => %{"intValue" => Integer.to_string(value)}}

  @doc false
  def put_if(map, true, key, value), do: Map.put(map, key, value)
  def put_if(map, false, _key, _value), do: map

  defp hex(id) when is_binary(id), do: String.replace(id, "-", "")
  defp hex(_id), do: nil

  defp span_id(%{step_run_id: step_run_id}) when is_binary(step_run_id),
    do: step_run_id |> hex() |> String.slice(-16, 16)

  defp span_id(%{run_id: nil}), do: nil
  defp span_id(event), do: event.run_id |> hex() |> String.slice(-16, 16)

  defp by(event), do: event |> Log.by_of() |> to_string()

  defp took(%{"ms" => ms}) when is_integer(ms) and ms >= 0, do: ms
  defp took(_meta), do: nil

  # A step's own line (`log_<level>`) may hold anything under any name, so nothing of it is a fact.
  defp fact(%{kind: "log_" <> _level}, _key), do: nil

  defp fact(%{meta: %{} = meta}, key) do
    case meta[key] do
      value when (is_binary(value) and value != "") or is_number(value) -> value
      _none -> nil
    end
  end

  defp fact(_event, _key), do: nil

  defp attribute(key, value) when is_integer(value), do: integer(key, value)
  defp attribute(key, value), do: text(key, value)

  @doc false
  def site_name(%{site: %{name: name}}), do: name
  def site_name(_event), do: nil
end
