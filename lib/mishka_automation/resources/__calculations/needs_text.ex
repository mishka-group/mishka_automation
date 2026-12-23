# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.NeedsText do
  @moduledoc """
  What a row waits for because it is missing now, as part of a sentence: `"Publish a post" is off`
  (#348, `MishkaAutomation.Engine.Needs`); nil when nothing is. `of:` names the row:

    * `:run`: what a held start or a run at a step waits for;
    * `:workflow`: what the starts of its live version need, and what its runs wait for at a step, for
      a workflow that is on.

  The reasons are asked once for all rows of a site, however many there are, and not at all when no row
  needs something.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Engine.Needs

  @impl true
  def load(_query, [of: :run], _context),
    do: [:site_id, :state, :held_for, :needs, :needs_at_step]

  def load(_query, [of: :workflow], _context), do: [:site_id, :state, :waits_for, :live_needs]

  @impl true
  def calculate(records, [of: of], _context) do
    rows = Enum.map(records, &{&1.site_id, needs(of, &1)})

    missing =
      rows
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {site_id, needs} ->
        {site_id, needs |> Enum.concat() |> Enum.uniq() |> Needs.missing(site_id)}
      end)

    Enum.map(rows, fn {site_id, needs} -> text(Map.take(missing[site_id], needs)) end)
  end

  defp needs(:run, %{state: :held, held_for: :needs, needs: needs}), do: needs
  defp needs(:run, %{state: :waiting, needs_at_step: needs}) when is_list(needs), do: needs
  defp needs(:workflow, %{state: :active} = workflow), do: Needs.all_of(workflow)
  defp needs(_of, _nothing), do: []

  defp text(missing) when missing == %{}, do: nil
  defp text(missing), do: Needs.short(missing)
end
