# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.JournalTrim do
  @moduledoc """
  A run's journal and its steps' logs (`MishkaAutomation.RunEvent`) are kept for as many days as
  the site says (`MishkaAutomation.Settings.SiteLimits.journal_days/1`, "Keep the journal for" on the
  Settings page), then trimmed; the run's own row stays.

  Every night at 03:17 AshOban runs `:trim` once for each active site
  (`MishkaAutomation.Resources.Actions.TrimJournal`), in the `automation` queue at the lowest
  priority. At 03:47 it runs `:trim_kept` the same way: the records of a run whose workflow keeps
  them for fewer days ("Keep run records for", `MishkaAutomation.Resources.Actions.TrimKept`). Only AshOban's private context passes its policy. A resource lists this fragment
  ahead of its other policy fragments: a bypass decides only before the policies that come after it.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [AshOban],
    authorizers: [Ash.Policy.Authorizer]

  oban do
    scheduled_actions do
      schedule :trim, "17 3 * * *" do
        action :trim
        queue(:automation)
        priority 3
        list_tenants(MishkaAutomation.Resources.Actions.TrimJournal)
        worker_module_name(MishkaAutomation.Engine.Workers.TrimJournal)
      end

      schedule :trim_kept, "47 3 * * *" do
        action :trim_kept
        queue(:automation)
        priority 3
        list_tenants(MishkaAutomation.Resources.Actions.TrimJournal)
        worker_module_name(MishkaAutomation.Engine.Workers.TrimKept)
      end
    end
  end

  actions do
    action :trim, :integer do
      description "Deletes the site's journal lines older than its days; answers how many went."
      run MishkaAutomation.Resources.Actions.TrimJournal
    end

    action :trim_kept, :integer do
      description "Forgets the records of the site's runs older than their workflow keeps them; answers how many lines and steps."
      run MishkaAutomation.Resources.Actions.TrimKept
    end

    destroy :trimmed do
      description "One line the trim deletes."
    end
  end

  policies do
    bypass [action([:trim, :trim_kept, :trimmed]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:trim, :trim_kept, :trimmed]) do
      forbid_if always()
    end
  end
end
