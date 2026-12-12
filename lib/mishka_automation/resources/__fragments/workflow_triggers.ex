# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowTriggers do
  @moduledoc """
  A `MishkaAutomation.Workflow`'s live triggers (`MishkaAutomation.Trigger`): `triggers`, how many
  it has (`trigger_count`), the Triggers tab's number (`shown_trigger_count`: a workflow can always
  be run by hand, so By hand counts as one when no trigger of its own is By hand), and the copy of its builder trigger card
  onto its builder row each time it goes live (`MishkaAutomation.Resources.Changes.SyncTriggers`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  changes do
    change MishkaAutomation.Resources.Changes.SyncTriggers,
      on: [:update],
      where: [
        action_is([
          :publish,
          :master_publish,
          :restore,
          :master_restore,
          :go_live,
          :master_go_live
        ])
      ]
  end

  relationships do
    has_many :triggers, MishkaAutomation.Trigger do
      public? true
      sort from_draft: :desc, inserted_at: :asc
      filter expr(is_nil(removed_at))
    end
  end

  aggregates do
    count :trigger_count, :triggers do
      public? true
      authorize? false
      description "How many triggers it has, the builder's included."
    end

    exists :by_hand_trigger, :triggers do
      public? true
      authorize? false
      filter expr(type == "manual")
      description "Whether one of its triggers is By hand."
    end
  end

  calculations do
    calculate :shown_trigger_count,
              :integer,
              expr(if by_hand_trigger, do: trigger_count, else: trigger_count + 1) do
      public? true

      description "The Triggers tab's number: its triggers, and the always-on By hand when none of them is By hand."
    end
  end
end
