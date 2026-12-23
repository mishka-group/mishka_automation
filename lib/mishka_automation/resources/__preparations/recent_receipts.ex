# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.RecentReceipts do
  @moduledoc """
  The reads `:recent` and `:master_recent` of `MishkaAutomation.Receipt`: keeps the receipts every
  argument names (`operation`, `status`, `source`, `actor_kind`, `subject_id`, `from` and `to` on
  `finished_at`), each narrowing and never widening what the reader may read, newest first, at
  most `limit` of them (20 by default, 100 at most).
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    args = query.arguments

    query
    |> keep(:operation, args[:operation])
    |> keep(:status, args[:status])
    |> keep(:source, args[:source])
    |> keep(:actor_kind, args[:actor_kind])
    |> keep(:subject_id, args[:subject_id])
    |> keep(:from, args[:from])
    |> keep(:to, args[:to])
    |> Ash.Query.sort(finished_at: :desc, id: :desc)
    |> Ash.Query.limit(args[:limit] || 20)
  end

  defp keep(query, _name, value) when value in [nil, ""], do: query
  defp keep(query, :operation, value), do: Ash.Query.filter(query, operation == ^value)
  defp keep(query, :status, value), do: Ash.Query.filter(query, status == ^value)
  defp keep(query, :source, value), do: Ash.Query.filter(query, source == ^value)
  defp keep(query, :actor_kind, value), do: Ash.Query.filter(query, actor_kind == ^value)
  defp keep(query, :subject_id, value), do: Ash.Query.filter(query, subject_id == ^value)
  defp keep(query, :from, value), do: Ash.Query.filter(query, finished_at >= ^value)
  defp keep(query, :to, value), do: Ash.Query.filter(query, finished_at <= ^value)
end
