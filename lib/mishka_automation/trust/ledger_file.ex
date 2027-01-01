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
  | `kind` | `raised`, `dropped`, `refused`, `undone`, `closed`, `expired`, `rule` |
  | `level` | the level it went to, or the one asked for when refused |
  | `workflow` | the workflow's name |
  | `what` | what happened ("Raised from level 2 to level 3") |
  | `why` | why and by whom |
  | `evidence` | the evidence kept with it |

  Cells are written as a runs file's are (`MishkaAutomation.Run.Export.csv/2`).
  """

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.{LevelChange, Scope}
  alias MishkaAutomation.Run.Export
  alias MishkaAutomation.SiteClock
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
    day = SiteClock.text(export.inserted_at, "%Y-%m-%d", export.site_id)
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

  @doc """
  How many entries History read with `args` (`args/1`) holds for `reader`: `{:ok, count}`, or the
  read's error. One query.
  """
  @spec count(map(), map()) :: {:ok, non_neg_integer()} | {:error, term()}
  def count(reader, args) do
    opts = Reads.reader(reader)

    LevelChange
    |> Ash.Query.for_read(Scope.action(reader, :history), args, opts)
    |> Ash.Query.unset([:sort, :load])
    |> Ash.count(opts)
  end

  @doc """
  The file of `export` for `reader` (`MishkaAutomation.Run.LogFile.reader/2`): `{body, count}`.
  It holds the entries written up to the export's own time (`inserted_at`), read newest first a
  page of 500 at a time after the last entry read (keyset paging on `inserted_at` and `id`), so an
  entry written while the file is made neither shows twice nor pushes another out. `progress` is
  called with the entries read so far after each page; `batch:` sets the page's size.
  """
  @spec make(
          MishkaAutomation.LedgerExport.t(),
          map(),
          (non_neg_integer() -> term()),
          keyword()
        ) ::
          {binary(), non_neg_integer()}
  def make(export, reader, progress \\ fn _written -> :ok end, opts \\ []) do
    every_site? = is_nil(reader.site_id)

    read = %{
      reader: reader,
      args: args(export),
      loads: if(every_site?, do: [:site], else: []),
      upto: export.inserted_at || DateTime.utc_now(),
      batch: Keyword.get(opts, :batch, @batch)
    }

    lines =
      {nil, 0}
      |> Stream.unfold(&next_page(&1, read, progress))
      |> Stream.flat_map(& &1)
      |> Enum.map(&line(&1, every_site?))

    header = ~w(when kind level workflow what why evidence)
    header = if every_site?, do: ["site" | header], else: header

    {Export.csv(header, lines), length(lines)}
  end

  defp next_page(:done, _read, _progress), do: nil

  defp next_page({after_key, so_far}, read, progress) do
    %{results: entries, more?: more?} = page(read, after_key)
    so_far = so_far + length(entries)
    progress.(so_far)

    case {more?, List.last(entries)} do
      {true, %{__metadata__: %{keyset: key}}} -> {entries, {key, so_far}}
      _last_page -> {entries, :done}
    end
  end

  defp page(read, after_key) do
    opts = Reads.reader(read.reader)
    upto = read.upto

    LevelChange
    |> Ash.Query.for_read(Scope.action(read.reader, :history), read.args, opts)
    |> Ash.Query.filter(inserted_at <= ^upto)
    |> Ash.Query.load(read.loads)
    |> Ash.read!(opts ++ [page: keyset(read.batch, after_key)])
  end

  defp keyset(limit, nil), do: [limit: limit]
  defp keyset(limit, key), do: [limit: limit, after: key]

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
