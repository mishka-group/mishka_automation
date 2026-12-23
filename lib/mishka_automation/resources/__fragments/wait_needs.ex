# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WaitNeeds do
  @moduledoc """
  The wait of a run at a step whose tool, or another thing it cannot run without, the site does not
  give now (`purpose: :needs`, kind `:timer`, #348, `MishkaAutomation.Engine.Needs`): the steps before it
  are done and kept, and nothing of them runs again.

  It keeps what is missing (`needs`). `:needs_met` ends it once nothing of that is: the step begins, at
  the same visit and attempt, and a person's yes it already had still holds. Its time (`until`) is the
  workflow's "A start waits at most"; then the step fails with the reason. As on a budget wait, the time
  it waited does not count against its run's time limit (`run_left_ms`).

  `:release_needing` is the job that lets go what waits, on every site: at once when something changed
  (`MishkaAutomation.Engine.Needs.changed/0`,
  `MishkaAutomation.Engine.Needs.Wake`), and every five minutes as the net.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshPostgres.DataLayer, AshOban]

  postgres do
    custom_indexes do
      # the open waits for something missing, of every site: what the job reads
      index [:run_id, :id],
        name: "mishka_automation_waits_open_needs_index",
        where: "state = 'open' AND purpose = 'needs'",
        all_tenants?: true
    end
  end

  oban do
    scheduled_actions do
      schedule :release_needing, "*/5 * * * *" do
        action :release_needing
        queue(:automation)

        # A change while the job already runs queues another: it may have read what the change changed.
        worker_opts(
          unique: [
            keys: [:primary_key, :action_arguments, :tenant],
            period: :infinity,
            states: [:available, :scheduled, :retryable]
          ]
        )

        worker_module_name(MishkaAutomation.Engine.Workers.ReleaseNeeding)
      end
    end
  end

  actions do
    action :release_needing, :integer do
      description "What waits for something that is back goes on: starts by their workflow's own job, runs at the step they wait at. Answers how many workflows and steps."

      argument :again, :boolean,
        description: "A second look, moments after something began to wait."

      run fn _input, _context -> {:ok, MishkaAutomation.Engine.Needs.Wake.run()} end
    end

    update :needs_met do
      description "What its step needs is there again: its run goes on at that step."
      require_atomic? false
      change filter(expr(state == :open and purpose == :needs))
      change set_attribute(:state, :answered)
      change set_attribute(:answered_at, &DateTime.utc_now/0)
      change set_attribute(:answer, %{"need" => "met"})
      emit MishkaAutomation.Engine.Signals, :wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :branch_wait_ended, dynamic?: true
      change MishkaAutomation.Resources.Changes.EmitWaitEnded
    end
  end

  attributes do
    attribute :needs, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "On a wait for something the step cannot run without: what is missing, each a reason's key and a name (`tool:blog:blog_post:publish`)."
    end
  end
end
