# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.LedgerSearch do
  @moduledoc """
  The ledger's order and filter (#37): the newest entry first, only the `kind` asked for (`raised`,
  `dropped`, `refused`), and only the entries every word of `q` finds in the workflow's name, the
  reason or who made it (`MishkaAutomation.Run.List.search/2`'s rule: up to eight words, each in
  any of them).
  """

  use Ash.Resource.Preparation

  require Ash.Expr
  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> kind(Ash.Query.get_argument(query, :kind))
    |> search(Ash.Query.get_argument(query, :q))
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
  end

  defp kind(query, nil), do: query
  defp kind(query, kind), do: Ash.Query.filter(query, kind == ^kind)

  defp search(query, text) when is_binary(text) do
    text
    |> String.split()
    |> Enum.take(8)
    |> Enum.reduce(query, &word/2)
  end

  defp search(query, _text), do: query

  defp word(word, query) do
    like = "%" <> String.replace(word, ~r/([\\%_])/, "\\\\\\1") <> "%"

    Ash.Query.filter(
      query,
      ilike(workflow.name, ^like) or ilike(reason, ^like) or ilike(by.email, ^like)
    )
  end
end
