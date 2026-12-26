# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.ChannelEventTrim do
  @moduledoc """
  What a chat told (`MishkaAutomation.ChannelEvent`) is kept for as many days as its account says
  (`keep_days`, 90 unless it is changed), then deleted, its text with it. What the site sent there
  (`MishkaAutomation.ChannelDelivery`) goes the same night. Every night at 03:41
  AshOban runs `:trim` once for each active site, in the `automation` queue at the lowest priority.
  Only AshOban's private context passes its policy.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [AshOban],
    authorizers: [Ash.Policy.Authorizer]

  oban do
    scheduled_actions do
      schedule :trim, "41 3 * * *" do
        action :trim
        queue(:automation)
        priority 3
        list_tenants(MishkaAutomation.Resources.Actions.TrimJournal)
        worker_module_name(MishkaAutomation.Channels.Workers.Trim)
      end
    end
  end

  actions do
    action :trim, :integer do
      description "Deletes what the site's chats told, and what it sent them, longer ago than their accounts keep it; answers how many went."
      run MishkaAutomation.Resources.Actions.TrimChannelEvents
    end

    destroy :trimmed do
      description "One heard event the trim deletes."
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
