# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.SignalTrim do
  @moduledoc """
  A site's signals (`MishkaAutomation.Signal`) are kept for as many days as its trigger defaults
  say ("Keep signals for", `MishkaAutomation.Triggers.Defaults`), then trimmed. Every night at
  03:27 AshOban runs `:trim` once for each active site (`MishkaAutomation.Resources.Actions.TrimSignals`),
  in the `automation` queue at the lowest priority. Only AshOban's private context passes its policy.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [AshOban],
    authorizers: [Ash.Policy.Authorizer]

  oban do
    scheduled_actions do
      schedule :trim, "27 3 * * *" do
        action :trim
        queue(:automation)
        priority 3
        list_tenants(MishkaAutomation.Resources.Actions.TrimJournal)
        worker_module_name(MishkaAutomation.Triggers.Workers.TrimSignals)
      end
    end
  end

  actions do
    action :trim, :integer do
      description "Deletes the site's signals older than its days; answers how many went."
      run MishkaAutomation.Resources.Actions.TrimSignals
    end

    destroy :trimmed do
      description "One signal the trim deletes."
    end
  end

  policies do
    bypass [action([:trim, :trimmed]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:trim, :trimmed]) do
      forbid_if always()
    end
  end
end
