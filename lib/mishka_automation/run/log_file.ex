# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.LogFile do
  @moduledoc """
  The CSV file of a `MishkaAutomation.LogExport`: one line for each line of the Control room's
  log its maker reads, kept as the export keeps it, newest first, with a header line. The lines
  are read as the maker reads them in the log (`MishkaAutomationWeb.Control.Page.log/5`, a page of
  500 at a time, one query each), and each says what its row and its details say:

  | Column | Holds |
  |---|---|
  | `site` | the line's site, only in a file made on All sites |
  | `when` | when it was written, ISO 8601 |
  | `level` | `debug`, `info`, `warn` or `error` |
  | `source` | `run`, `step`, `decision`, `system`, ... |
  | `kind` | what the line is (`run_started`, `step_failed`, ...) |
  | `workflow` | its workflow's name |
  | `run` | its run's number in its site |
  | `step` | its step's id, empty for a run's line |
  | `message` | the sentence the log shows |
  | `by` | `engine` or `person` |
  | `took` | how long the step took, in milliseconds, when it says |
  | `trace` | the run's trace id (`tr-` and the end of its id) |

  A line's `meta` is never written beside what the columns say, so nothing a step keeps leaves.
  Cells are written as a runs file's are (`MishkaAutomation.Run.Export.csv/2`).
  """

  alias MishkaAutomation.Run.{Export, Log}
  alias MishkaAutomationWeb.Control.Page

  @kept_days 7
  @batch 500
  @fields [
    :since,
    :level,
    :source,
    :q,
    :by,
    :run_id,
    :workflow_id,
    :project_id,
    :started_by
  ]

  @doc """
  The file of a made `export`, for the core's `MishkaCmsCoreWeb.DownloadController` (the route in
  `MishkaAutomationWeb.Routes`): its body, `log-<day>.csv` and its type.
  """
  @spec file(MishkaAutomation.LogExport.t()) ::
          {:ok, %{body: binary(), filename: String.t(), content_type: String.t()}} | :error
  def file(%MishkaAutomation.LogExport{body: body} = export) when is_binary(body) do
    day = export.inserted_at |> DateTime.to_date() |> Date.to_iso8601()
    {:ok, %{body: body, filename: "log-#{day}.csv", content_type: "text/csv"}}
  end

  def file(_export), do: :error

  @doc "When a file made now is deleted: in 7 days."
  @spec expires_at() :: DateTime.t()
  def expires_at, do: DateTime.add(DateTime.utc_now(), @kept_days, :day)

  @doc "The file of `export` for `actor` (its maker): `{body, count}`."
  @spec make(MishkaAutomation.LogExport.t(), map()) :: {binary(), non_neg_integer()}
  def make(export, actor) do
    args = args(export)
    every_site? = is_nil(actor.site_id)
    loads = if every_site?, do: [site: [:name]], else: []

    lines =
      {:start, nil}
      |> Stream.unfold(fn
        nil ->
          nil

        {_step, keyset} ->
          {lines, more?, last} = Page.log(actor, args, keyset, @batch, loads)
          {lines, if(more?, do: {:next, last})}
      end)
      |> Stream.flat_map(& &1)
      |> Enum.map(&line(&1, every_site?))

    header = ~w(when level source kind workflow run step message by took trace)
    header = if every_site?, do: ["site" | header], else: header

    {Export.csv(header, lines), length(lines)}
  end

  defp args(export) do
    export
    |> Map.take(@fields)
    |> Map.put(:site_id, export.event_site_id)
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp line(event, every_site?) do
    own = [
      event.at,
      event.level,
      event.source,
      event.kind,
      event.workflow_name,
      event.run_number,
      event.step_id,
      event.message,
      if(event.by_person, do: "person", else: "engine"),
      took(event.meta),
      Log.trace_id(event.run_id)
    ]

    if every_site?, do: [site_name(event) | own], else: own
  end

  defp took(%{"ms" => ms}) when is_integer(ms) and ms >= 0, do: ms
  defp took(_meta), do: nil

  defp site_name(%{site: %{name: name}}), do: name
  defp site_name(_event), do: nil
end
