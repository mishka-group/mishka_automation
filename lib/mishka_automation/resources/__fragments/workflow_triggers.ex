# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowTriggers do
  @moduledoc """
  A `MishkaAutomation.Workflow`'s live triggers (`MishkaAutomation.Trigger`): `triggers`, how many
  it has (`trigger_count`, the Triggers tab's number), and the copy of its builder trigger card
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
  end
end
