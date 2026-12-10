# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.ReceiptLog do
  @moduledoc """
  The reads `:log` and `:master_log` of `MishkaAutomation.Receipt`: keeps the receipts the
  arguments name (`MishkaAutomation.Receipts.Log.filter/2`), newest first by `finished_at`, so
  the keyset pages follow the `(site_id, finished_at)` index.
  """

  use Ash.Resource.Preparation

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> MishkaAutomation.Receipts.Log.filter(query.arguments)
    |> Ash.Query.sort(finished_at: :desc, id: :desc)
  end
end
