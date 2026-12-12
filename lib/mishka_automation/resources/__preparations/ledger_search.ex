# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.LedgerSearch do
  @moduledoc """
  The ledger's order and filter (#37): the newest entry first, only the `kind` asked for (`raised`,
  `dropped`, `refused`), only the entries nobody made (`alone`, a level dropped by itself) and
  those written from `since` on, when they are given, and only the entries every word of `q` finds
  in the workflow's name (as the entry keeps it, `workflow_name`), the reason or who made it (`MishkaAutomation.Run.List.search/2`'s rule: up to eight words, each in
  any of them).
  """

  use Ash.Resource.Preparation

  require Ash.Expr
  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> kind(Ash.Query.get_argument(query, :kind))
    |> alone(Ash.Query.get_argument(query, :alone))
    |> since(Ash.Query.get_argument(query, :since))
    |> search(Ash.Query.get_argument(query, :q))
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
  end

  defp kind(query, nil), do: query
  defp kind(query, kind), do: Ash.Query.filter(query, kind == ^kind)

  defp alone(query, true), do: Ash.Query.filter(query, is_nil(by_id))
  defp alone(query, _anyone), do: query

  defp since(query, %DateTime{} = since), do: Ash.Query.filter(query, inserted_at >= ^since)
  defp since(query, _always), do: query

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
      ilike(workflow_name, ^like) or ilike(reason, ^like) or ilike(by.email, ^like)
    )
  end
end
