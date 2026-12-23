# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunPage do
  @moduledoc """
  What One run's page (#57) reads and does on a `MishkaAutomation.Run`:

    * `stopped_by`, the person who stopped it (`:cancel` relates its actor);
    * `restarted_from` and `from_step_id`, for a run made by "Run again from this step": the run
      it was made from and the step it began at;
    * `newer_runs`, the runs of its workflow started after it, counted as `newer_count`, the
      newest of them `newest_id` ("{n} newer runs started since", "Follow the newest run");
    * `card_ends`, how each card it asked a person about a step ended, the level's gate too
      ("A person approved one step. One card ended with no answer."), and `tool_card_ends`, how the
      cards of its agents' tools did, which are no steps, with `allowed_refused`, how many of the
      calls a person allowed there were refused after it (a rule added since, a right taken away);
    * `cut_at_work`, whether a stop came while one of its steps worked, in any branch: a service
      outside may still have got that step's call;
    * `:start_from`, "Run again from this step": a new run of the same workflow with the same
      input and sandbox, whose steps before the failed one are kept, not run again
      (`MishkaAutomation.Resources.Changes.StartFrom`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    create :start_from do
      description "Starts a failed run again from the step it failed at: the same input, the steps before it kept."
      argument :run_id, :uuid, allow_nil?: false
      validate {TenantContext, require_master: false}
      change set_attribute(:started_by_kind, :person)
      change relate_actor(:started_by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.StartFrom
      change MishkaAutomation.Resources.Changes.HubStart
      change MishkaAutomation.Resources.Changes.StartRun
      change MishkaAutomation.Resources.Changes.EnqueueAdvance
    end

    create :master_start_from do
      description "Starts a failed run of the site named again from the step it failed at: a master."
      accept [:site_id]
      argument :run_id, :uuid, allow_nil?: false
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:started_by_kind, :person)
      change relate_actor(:started_by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.StartFrom
      change MishkaAutomation.Resources.Changes.HubStart
      change MishkaAutomation.Resources.Changes.StartRun
      change MishkaAutomation.Resources.Changes.EnqueueAdvance
    end
  end

  changes do
    change relate_actor(:stopped_by, allow_nil?: true),
      on: [:update],
      where: [action_is([:cancel, :master_cancel])]
  end

  attributes do
    attribute :from_step_id, :string do
      public? true
      description "The step a run made by \"Run again from this step\" began at."
    end
  end

  relationships do
    belongs_to :stopped_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "The person who stopped it."
    end

    belongs_to :restarted_from, MishkaAutomation.Run do
      public? true
      description "The failed run it was started again from."
    end

    belongs_to :parent_run, MishkaAutomation.Run do
      public? true

      description "The run whose \"Run another workflow\" step started it (`MishkaAutomation.StepType.Subflow`)."
    end

    has_many :child_runs, MishkaAutomation.Run do
      public? true
      destination_attribute :parent_run_id
      sort inserted_at: :asc
      description "The runs its \"Run another workflow\" steps started."
    end

    has_many :newer_runs, MishkaAutomation.Run do
      public? true
      no_attributes? true
      filter expr(workflow_id == parent(workflow_id) and inserted_at > parent(inserted_at))
      description "The runs of its workflow started after it."
    end
  end

  aggregates do
    count :child_count, :child_runs do
      public? true
      description "How many runs its \"Run another workflow\" steps started."
    end

    count :newer_count, :newer_runs do
      public? true
      description "How many runs of its workflow started after it."
    end

    first :newest_id, :newer_runs, :id do
      public? true
      sort inserted_at: :desc
      description "The newest run of its workflow, when one started after it."
    end

    list :card_ends, :waits, :answer_kind do
      public? true
      include_nil? true

      filter expr(
               kind == :decision and purpose in [:step, :level_gate, :review] and
                 (is_nil(card_class) or card_class != "tool_review") and
                 state in [:answered, :expired]
             )

      multitenancy :bypass
      authorize? false

      description "How each card it asked a person about a step ended, in every branch: the step's own, the level's before it and its Guard's look; the answer's kind, nil for one nobody answered in time."
    end

    list :tool_card_ends, :waits, :answer_kind do
      public? true
      include_nil? true

      filter expr(
               kind == :decision and card_class == "tool_review" and
                 state in [:answered, :expired]
             )

      multitenancy :bypass
      authorize? false

      description "How each card an agent's tools waited on ended: the answer's kind, nil for one nobody answered in time."
    end

    exists :cut_at_work, :step_runs do
      public? true

      filter expr(
               state == :cancelled and branches_total == 0 and not is_nil(finished_at) and
                 not is_nil(risk_kind)
             )

      multitenancy :bypass
      authorize? false

      description "Whether the run was stopped while a step of it worked, in any branch. A step that only steers the run asks nobody outside."
    end

    count :allowed_refused, :hub_calls do
      public? true

      filter expr(
               asked_first and outcome == :refused and
                 (is_nil(reason) or reason not in ["rejected", "expired", "server_removed"])
             )

      multitenancy :bypass
      authorize? false

      description "How many calls of its agents' tools a person allowed and the hub's door then refused."
    end
  end
end
