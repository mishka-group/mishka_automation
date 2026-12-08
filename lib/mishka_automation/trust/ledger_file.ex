# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.LedgerFile do
  @moduledoc """
  The CSV file of a `MishkaAutomation.LedgerExport`: one line for each ledger entry its maker
  reads, kept as the export keeps it, newest first, with a header line. The entries are read as
  the maker reads them on Trust and budgets (`MishkaAutomationWeb.Trust.Page.ledger_records/4`, a
  page of 500 at a time), and each line says what the ledger's drawer says of it
  (`MishkaAutomationWeb.Trust.Page.entry/3`), with people by name, never "You":

  | Column | Holds |
  |---|---|
  | `site` | the entry's site, only in a file made on All sites |
  | `when` | when it was written, ISO 8601 |
  | `kind` | `raised`, `dropped`, `refused` or `undone` |
  | `level` | the level it went to, or the one asked for when refused |
  | `what` | what happened ("Stock sync raised 2 to 3") |
  | `by` | who did it, "The engine" for a drop nobody made |
  | `why` | the reason |
  | `evidence` | the evidence on record at that moment |

  Cells are written as a runs file's are (`MishkaAutomation.Run.Export.csv/2`).
  """

  alias MishkaAutomation.Run.Export
  alias MishkaAutomationWeb.Trust.Page

  @kept_days 7
  @batch 500

  @doc """
  The file of a made `export`, for the core's `MishkaCmsCoreWeb.DownloadController` (the route in
  `MishkaAutomationWeb.Routes`): its body, `ledger-<day>.csv` and its type.
  """
  @spec file(MishkaAutomation.LedgerExport.t()) ::
          {:ok, %{body: binary(), filename: String.t(), content_type: String.t()}} | :error
  def file(%MishkaAutomation.LedgerExport{body: body} = export) when is_binary(body) do
    day = export.inserted_at |> DateTime.to_date() |> Date.to_iso8601()
    {:ok, %{body: body, filename: "ledger-#{day}.csv", content_type: "text/csv"}}
  end

  def file(_export), do: :error

  @doc "When a file made now is deleted: in 7 days."
  @spec expires_at() :: DateTime.t()
  def expires_at, do: DateTime.add(DateTime.utc_now(), @kept_days, :day)

  @doc "The file of `export` for `actor` (its maker): `{body, count}`."
  @spec make(MishkaAutomation.LedgerExport.t(), map()) :: {binary(), non_neg_integer()}
  def make(export, actor) do
    args = args(export)
    every_site? = is_nil(actor.site_id)

    lines =
      0
      |> Stream.unfold(fn
        nil ->
          nil

        offset ->
          %{entries: entries, more?: more?} = Page.ledger_records(actor, args, offset, @batch)
          {entries, if(more?, do: offset + length(entries))}
      end)
      |> Stream.flat_map(& &1)
      |> Enum.map(&line(&1, every_site?))

    header = ~w(when kind level what by why evidence)
    header = if every_site?, do: ["site" | header], else: header

    {Export.csv(header, lines), length(lines)}
  end

  defp args(export) do
    %{kind: export.kind, q: export.q, alone: export.alone, since: export.since}
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp line(record, every_site?) do
    entry = Page.entry(record, nil)

    own = [
      record.inserted_at,
      record.kind,
      record.level,
      entry.what,
      entry.by,
      entry.reason,
      entry.evidence
    ]

    if every_site?, do: [entry.site | own], else: own
  end
end
