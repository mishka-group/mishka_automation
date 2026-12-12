# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.LedgerFile do
  @moduledoc """
  The CSV file of a `MishkaAutomation.LedgerExport`: one line for each entry of the level history
  its maker reads, kept as the export keeps it (kind, words, workflow), newest first, with a
  header line. The entries are read as the maker reads them on the Trust page's History
  (`MishkaAutomation.LevelChange :history`, `:master_history` for a master on All sites, a page
  of 500 at a time), and each line says what History says of it
  (`MishkaAutomationWeb.Trust.History`), with people by name, never "You":

  | Column | Holds |
  |---|---|
  | `site` | the entry's site, only in a file made on All sites |
  | `when` | when it was written, ISO 8601 (UTC) |
  | `kind` | `raised`, `dropped`, `refused`, `undone`, `closed`, `expired`… |
  | `level` | the level it went to, or the one asked for when refused |
  | `workflow` | the workflow's name |
  | `what` | what happened ("Raised from level 2 to level 3") |
  | `why` | why and by whom |
  | `evidence` | the evidence kept with it |

  Cells are written as a runs file's are (`MishkaAutomation.Run.Export.csv/2`).
  """

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.{LevelChange, Scope}
  alias MishkaAutomation.Run.Export
  alias MishkaAutomationWeb.Helpers
  alias MishkaAutomationWeb.Trust.History

  @kept_days 7
  @batch 500

  @doc """
  The file of a made `export`, for the core's `MishkaCmsCoreWeb.DownloadController` (the route in
  `MishkaAutomationWeb.Routes`): its body, `level-history-<day>.csv` and its type.
  """
  @spec file(MishkaAutomation.LedgerExport.t()) ::
          {:ok, %{body: binary(), filename: String.t(), content_type: String.t()}} | :error
  def file(%MishkaAutomation.LedgerExport{body: body} = export) when is_binary(body) do
    day = export.inserted_at |> DateTime.to_date() |> Date.to_iso8601()
    {:ok, %{body: body, filename: "level-history-#{day}.csv", content_type: "text/csv"}}
  end

  def file(_export), do: :error

  @doc "When a file made now is deleted: in 7 days."
  @spec expires_at() :: DateTime.t()
  def expires_at, do: DateTime.add(DateTime.utc_now(), @kept_days, :day)

  @doc """
  The arguments of History's read the export keeps: its kind, words and workflow, and the drops
  nobody made since the start of its `by_itself` period, as the hidden filter of History keeps
  them (`MishkaAutomation.Resources.Fragments.LevelChangeTable.by_itself/3`).
  """
  @spec args(map()) :: map()
  def args(export) do
    %{of_kind: export.kind, q: export.q, workflow_id: export.workflow_id}
    |> Map.merge(by_itself(export))
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp by_itself(%{by_itself: period} = export) when period in ["today", "this_month"] do
    zone = MishkaAutomation.Run.List.zone(export.site_id)
    %{alone: true, since: MishkaAutomation.Run.List.since(period, DateTime.utc_now(), zone)}
  end

  defp by_itself(_export), do: %{}

  @doc "How many entries History read with `args` (`args/1`) holds for `reader`. One query."
  @spec count(map(), map()) :: non_neg_integer()
  def count(reader, args) do
    opts = Reads.reader(reader)

    LevelChange
    |> Ash.Query.for_read(Scope.action(reader, :history), args, opts)
    |> Ash.Query.unset([:sort, :load])
    |> Ash.count(opts)
    |> case do
      {:ok, count} -> count
      {:error, _error} -> 0
    end
  end

  @doc """
  The file of `export` for `reader` (`MishkaAutomation.Run.LogFile.reader/2`): `{body, count}`.
  `progress` is called with the entries read so far after each page of 500.
  """
  @spec make(MishkaAutomation.LedgerExport.t(), map(), (non_neg_integer() -> term())) ::
          {binary(), non_neg_integer()}
  def make(export, reader, progress \\ fn _written -> :ok end) do
    args = args(export)
    every_site? = is_nil(reader.site_id)
    loads = if every_site?, do: [:site], else: []

    lines =
      0
      |> Stream.unfold(fn
        nil ->
          nil

        offset ->
          %{results: entries, more?: more?} = page(reader, args, loads, offset)
          progress.(offset + length(entries))
          {entries, if(more?, do: offset + length(entries))}
      end)
      |> Stream.flat_map(& &1)
      |> Enum.map(&line(&1, every_site?))

    header = ~w(when kind level workflow what why evidence)
    header = if every_site?, do: ["site" | header], else: header

    {Export.csv(header, lines), length(lines)}
  end

  defp page(reader, args, loads, offset) do
    opts = Reads.reader(reader)

    LevelChange
    |> Ash.Query.for_read(Scope.action(reader, :history), args, opts)
    |> Ash.Query.load(loads)
    |> Ash.read!(opts ++ [page: [limit: @batch, offset: offset]])
  end

  defp line(entry, every_site?) do
    own = [
      entry.inserted_at,
      entry.kind,
      entry.level,
      History.workflow_name(entry),
      History.title(entry),
      History.note(entry, nil),
      History.evidence_text(entry.evidence)
    ]

    if every_site?, do: [Helpers.site_name(entry) | own], else: own
  end
end
