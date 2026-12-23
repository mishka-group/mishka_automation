# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Trim do
  @moduledoc """
  The nightly `:trim` of the coding tasks: for the action's site, removes every task that was over
  before the days the site keeps its journal (`MishkaAutomation.Settings.SiteLimits.journal_days/1`),
  with its lines and messages, in one statement.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.CodingTask
  alias MishkaAutomation.Settings.SiteLimits

  @impl true
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant
    before = DateTime.add(DateTime.utc_now(), -SiteLimits.journal_days(site_id), :day)

    CodingTask
    |> Ash.Query.filter(state in ^CodingTask.ended() and ended_at < ^before)
    |> Ash.bulk_destroy(:trimmed, %{},
      tenant: site_id,
      authorize?: false,
      strategy: [:atomic, :stream],
      return_errors?: true
    )
    |> case do
      %{status: :success} -> {:ok, :trimmed}
      %{errors: errors} -> {:error, errors}
    end
  end
end
