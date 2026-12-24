# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Evidence do
  @moduledoc """
  Removes the evidence of old receipts, for the nightly job
  (`MishkaAutomation.Resources.Actions.PurgeReceipts`): of a receipt's stages only the one that stopped
  it is left (`MishkaAutomation.Receipts.stopped_at/2`'s rule), without what was expected and seen, so
  a page still says where it stopped.

  It is one statement a slice, on the database's own copy of the stages, so nothing is read here and
  written back over evidence that came late meanwhile.
  """

  alias MishkaAutomation.Receipt

  @doc """
  Removes the evidence of the receipts of `site_id` that finished before `before`, up to the row
  `last` (`nil`: all of them), and answers how many there were.
  """
  @spec remove(String.t(), DateTime.t(), struct() | nil) :: {:ok, non_neg_integer()}
  def remove(site_id, before, last) do
    %{num_rows: count} =
      AshPostgres.DataLayer.Info.repo(Receipt, :mutate).query!(
        """
        UPDATE mishka_automation_receipts AS r
        SET thinned_at = $5,
          stages = ARRAY(
            SELECT s.stage - 'expected' - 'observed' - 'limits'
            FROM unnest(r.stages) WITH ORDINALITY AS s(stage, n)
            WHERE s.stage->>'status' NOT IN ('verified', 'skipped')
            ORDER BY s.stage->>'status' <> 'failed', s.stage->>'name' <> ALL(r.required), s.n
            LIMIT 1
          )
        WHERE r.site_id = $1 AND r.thinned_at IS NULL AND r.finished_at < $2
          AND ($3::timestamp IS NULL OR (r.finished_at, r.id) <= ($3, $4::uuid))
        """,
        [Ecto.UUID.dump!(site_id), DateTime.to_naive(before)] ++
          up_to(last) ++ [NaiveDateTime.utc_now()]
      )

    {:ok, count}
  end

  defp up_to(nil), do: [nil, nil]
  defp up_to(last), do: [DateTime.to_naive(last.finished_at), Ecto.UUID.dump!(last.id)]
end
