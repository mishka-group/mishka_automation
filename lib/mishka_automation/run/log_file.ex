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
  | `run` | its run's number in its site |
  | `step` | its step's id, empty for a run's line |
  | `message` | the sentence the log shows, only when the export keeps the text |
  | `by` | `engine` or `person` |
  | `took` | how long the step took, in milliseconds, when it says |
  | `trace` | the run's trace id as the page shows it (`tr-` and the end of its id) |

  JSON lines add `trace_id` (the run's id as 32 hex digits) and `span_id` (16 hex digits: the
  step run's for a step's line, the run's own for a run's line). OpenTelemetry writes one OTLP
  JSON logs document (`resourceLogs`) whose records carry the same `traceId` and `spanId`, the
  level as `severityNumber` and `severityText`, the line's fields as attributes and, when the text
  is kept, its message as `body`.

  A line's `meta` is never written, so nothing a step keeps leaves. CSV cells are written as a
  runs file's are (`MishkaAutomation.Run.Export.csv/2`).
  """

  alias MishkaAutomation.Helpers.Reads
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
  @severity %{debug: {5, "DEBUG"}, info: {9, "INFO"}, warn: {13, "WARN"}, error: {17, "ERROR"}}
  @files %{
    csv: {"csv", "text/csv"},
    jsonl: {"jsonl", "application/x-ndjson"},
    otel: {"json", "application/json"}
  }

  @doc """
  The file of a written `export`, for the core's `MishkaCmsCoreWeb.DownloadController` (the route
  in `MishkaAutomationWeb.Routes`): its body, `automation-events.<csv|jsonl|json>` and its type.
  """
  @spec file(MishkaAutomation.LogExport.t()) ::
          {:ok, %{body: binary(), filename: String.t(), content_type: String.t()}} | :error
  def file(%MishkaAutomation.LogExport{state: :ready, body: body, format: format})
      when is_binary(body) do
    {extension, type} = Map.fetch!(@files, format)
    {:ok, %{body: body, filename: "automation-events." <> extension, content_type: type}}
  end

  def file(_export), do: :error

  @doc "When a file made now is deleted: in 7 days."
  @spec expires_at() :: DateTime.t()
  def expires_at, do: DateTime.add(DateTime.utc_now(), @kept_days, :day)

  @doc "The arguments of the log's read (`MishkaAutomation.Run.Log.filter/2`) that `export` keeps."
  @spec args(map()) :: map()
  def args(export) do
    export
    |> Map.take(@fields)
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
  How many lines the log read with `args` (`args/1`) holds for `reader`, as its page reads them
  (`:log`, or `:master_log` for a master on All sites): what an export will hold. One query.
  """
  @spec count(map(), map()) :: non_neg_integer()
  def count(reader, args) do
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
  def make(export, reader, progress \\ fn _written -> :ok end) do
    args = args(export)
    every_site? = is_nil(reader.site_id)
    loads = if every_site?, do: [site: [:name]], else: []

    {pages, count} =
      {:start, nil}
      |> Stream.unfold(fn
        nil ->
          nil

        {_step, keyset} ->
          {lines, more?, last} = Page.log(reader, args, keyset, @batch, loads)
          {lines, if(more?, do: {:next, last})}
      end)
      |> Enum.reduce({[], 0}, fn lines, {pages, written} ->
        written = written + length(lines)
        progress.(written)
        {[lines | pages], written}
      end)

    events = pages |> Enum.reverse() |> Enum.concat()
    text? = not export.leave_out_text

    {write(export.format, events, every_site?, text?), count}
  end

  defp write(:csv, events, every_site?, text?) do
    header =
      ~w(when level source kind workflow run step) ++
        if(text?, do: ["message"], else: []) ++ ~w(by took trace)

    header = if every_site?, do: ["site" | header], else: header
    Export.csv(header, Enum.map(events, &row(&1, every_site?, text?)))
  end

  defp write(:jsonl, events, every_site?, text?),
    do: Enum.map_join(events, &[Jason.encode!(record(&1, every_site?, text?)), "\n"])

  defp write(:otel, events, every_site?, text?) do
    Jason.encode!(%{
      "resourceLogs" => [
        %{
          "resource" => %{"attributes" => [text("service.name", "mishka_automation")]},
          "scopeLogs" => [
            %{
              "scope" => %{"name" => "mishka_automation"},
              "logRecords" => Enum.map(events, &otel(&1, every_site?, text?))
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
        [by(event), took(event.meta), Log.trace_id(event.run_id)]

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
    |> put_if(text?, "message", event.message)
    |> put_if(every_site?, "site", site_name(event))
  end

  defp otel(event, every_site?, text?) do
    {number, word} = Map.fetch!(@severity, event.level)
    time = event.at |> DateTime.to_unix(:nanosecond) |> Integer.to_string()

    attributes =
      [
        text("event.name", event.kind),
        text("mishka.source", to_string(Log.source_of(event.kind))),
        text("mishka.workflow", event.workflow_name),
        integer("mishka.run", event.run_number),
        text("mishka.step", event.step_id),
        text("mishka.by", by(event)),
        integer("mishka.took_ms", took(event.meta)),
        if(every_site?, do: text("mishka.site", site_name(event)))
      ]
      |> Enum.reject(&is_nil/1)

    %{
      "timeUnixNano" => time,
      "observedTimeUnixNano" => time,
      "severityNumber" => number,
      "severityText" => word,
      "traceId" => hex(event.run_id),
      "spanId" => span_id(event),
      "attributes" => attributes
    }
    |> put_if(text?, "body", %{"stringValue" => event.message})
  end

  defp text(_key, nil), do: nil
  defp text(key, value), do: %{"key" => key, "value" => %{"stringValue" => to_string(value)}}

  defp integer(_key, nil), do: nil

  defp integer(key, value),
    do: %{"key" => key, "value" => %{"intValue" => Integer.to_string(value)}}

  defp put_if(map, true, key, value), do: Map.put(map, key, value)
  defp put_if(map, false, _key, _value), do: map

  defp hex(id) when is_binary(id), do: String.replace(id, "-", "")
  defp hex(_id), do: nil

  defp span_id(%{step_run_id: step_run_id}) when is_binary(step_run_id),
    do: step_run_id |> hex() |> String.slice(-16, 16)

  defp span_id(event), do: event.run_id |> hex() |> String.slice(-16, 16)

  defp by(%{by_person: true}), do: "person"
  defp by(_event), do: "engine"

  defp took(%{"ms" => ms}) when is_integer(ms) and ms >= 0, do: ms
  defp took(_meta), do: nil

  defp site_name(%{site: %{name: name}}), do: name
  defp site_name(_event), do: nil
end
