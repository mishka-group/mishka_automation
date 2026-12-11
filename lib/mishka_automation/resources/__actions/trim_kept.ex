# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.TrimKept do
  @moduledoc """
  The `:trim_kept` action of `MishkaAutomation.RunEvent` (`MishkaAutomation.Resources.Fragments.JournalTrim`):
  for the action's site, forgets the records of every run that ended longer ago than its workflow
  keeps them ("Keep run records for" on One workflow's Settings, the workflow's `keep_days`:
  "Inputs, outputs and logs of each step"). The run's journal and log lines are deleted and its
  steps' input and output are emptied, each in one statement (and one count before it); the run's
  own row, its steps and their outcomes stay, so the lists, the numbers and the lane still read.

  The site's own limit (`MishkaAutomation.Settings.SiteLimits.journal_days/1`, the `:trim` next to
  it) still deletes every line older than the site keeps them, so a run's lines go at the sooner of
  the two.

  ## Telemetry

    * `[:mishka_cms, :automation_journal, :kept_trimmed]` after each site's trim, with the
      measurements `:lines` (journal and log lines deleted) and `:steps` (step records emptied),
      and the metadata `:site_id`.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.{RunEvent, StepRun}

  @trimmed [:mishka_cms, :automation_journal, :kept_trimmed]
  @ended [:succeeded, :failed, :cancelled, :skipped]

  @doc "The telemetry event of a trim, see the moduledoc."
  @spec trimmed_event() :: [atom()]
  def trimmed_event, do: @trimmed

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant
    opts = [tenant: site_id, authorize?: false]

    lines =
      Ash.Query.filter(
        RunEvent,
        run.state in ^@ended and run.finished_at < ago(run.workflow.keep_days, :day)
      )

    steps =
      Ash.Query.filter(
        StepRun,
        (not is_nil(input) or not is_nil(output)) and run.state in ^@ended and
          run.finished_at < ago(run.workflow.keep_days, :day)
      )

    counts = %{lines: Ash.count!(lines, opts), steps: Ash.count!(steps, opts)}

    with %Ash.BulkResult{status: :success} <-
           Ash.bulk_destroy(lines, :trimmed, %{}, bulk(opts)),
         %Ash.BulkResult{status: :success} <- Ash.bulk_update(steps, :forget, %{}, bulk(opts)) do
      :telemetry.execute(@trimmed, counts, %{site_id: site_id})
      {:ok, counts.lines + counts.steps}
    else
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

  defp bulk(opts),
    do: opts ++ [strategy: [:atomic, :stream], return_records?: false, return_errors?: true]
end
