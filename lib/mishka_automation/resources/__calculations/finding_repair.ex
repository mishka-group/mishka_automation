# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.FindingRepair do
  @moduledoc """
  What the check of a `MishkaAutomation.Finding` said in each round of the run that met it last, and in
  which one it passed (`t:MishkaAutomation.Evals.Repairs.how/0`); nil for one whose verdicts are gone. One query for the findings of a site in the read, whatever their
  count; a master's read on All sites has one for each site it holds.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Evals.Repairs

  @impl true
  def load(_query, _opts, _context), do: [:site_id, :last_run_id, :step_id, :check, :check_name]

  @impl true
  def calculate(findings, _opts, _context) do
    how =
      findings
      |> Enum.reject(&is_nil(&1.last_run_id))
      |> Enum.group_by(& &1.site_id)
      |> Enum.reduce(%{}, fn {site_id, of_site}, how ->
        Map.merge(how, Repairs.how(of_site, tenant: site_id, authorize?: false))
      end)

    Enum.map(findings, &how[&1.id])
  end
end
