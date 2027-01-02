# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.FindingRepair do
  @moduledoc """
  What the check of a `MishkaAutomation.Finding` said in each round of the run that met it last, and in
  which one it passed (`t:MishkaAutomation.Evals.Repairs.how/0`); nil for one whose verdicts are gone. One query for the findings of a read, whatever their count and
  however many sites they are of.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Evals.Repairs

  @impl true
  def load(_query, _opts, _context), do: [:site_id, :last_run_id, :step_id, :check, :check_name]

  @impl true
  def calculate(findings, _opts, _context) do
    met = Enum.reject(findings, &is_nil(&1.last_run_id))

    how =
      case met |> Enum.map(& &1.site_id) |> Enum.uniq() do
        [site_id] -> Repairs.how(met, site_id)
        _sites -> Repairs.how(met, nil)
      end

    Enum.map(findings, &how[&1.id])
  end
end
