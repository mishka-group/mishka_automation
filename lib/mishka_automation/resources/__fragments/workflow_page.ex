# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowPage do
  @moduledoc """
  What One workflow (#56) needs of a `MishkaAutomation.Workflow` beyond the Workflows list.

  ## Its own settings

  How it runs, set on its Settings tab and kept on the workflow, not in a version, so a change
  holds at once without a publish:

    * `max_run_seconds`: how long a run may take. Empty takes the site's Automation setting, `0`
      is no limit, and the workflow's own wins over the site's, the config's and the built-in
      (`MishkaAutomation.Defaults.run_limit/2`, read when a run starts). The builder sets the same
      value beside the trigger: it rides in the draft it saves as `limits.max_run_seconds`, and
      `:save_draft` moves it here (`MishkaAutomation.Resources.Changes.SaveDraft`);
    * `remind_after_minutes`: when the people who answer its cards are reminded, empty for the
      site's, `0` for never;
    * `card_wait_hours` and `card_then`: how long one of its cards waits, and what happens then;
    * `tell_owner`: how its owner hears about failures and held runs;
    * `max_parallel_runs`, `step_retries` and `keep_days`: runs at the same time, the tries of a
      step that is safe to repeat, and how long run records are kept.

  `:update_settings` saves them with the name, the sentence of what it does and the owner
  (publisher). Moving it to another project stays `:move`, asked first on the page.

  ## Before it goes live

  `to_do` lists what it still needs (`MishkaAutomation.Workflow.ToDo`, with the items other
  extensions add on `"automation:workflow:to_do"`). A person publishes from its page with
  `:go_live`, refused while an item is open
  (`MishkaAutomation.Resources.Validations.ToDoDone`); `:publish` stays the unchecked way the
  builder and code use.

  ## A copy, and deleting it

  `:duplicate` makes a copy as a draft at level 1 (`MishkaAutomation.Resources.Changes.Duplicate`).
  `:destroy` works at once for a workflow that never ran, and for one with runs only once it has
  been archived for 90 days (`MishkaAutomation.Resources.Validations.MayDelete`).

  ## Its level history

  Making it and lowering its level emit `:level_changed` (`MishkaAutomation.Signals`), which
  `MishkaAutomation.LevelChange` keeps as its history.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  actions do
    update :update_settings do
      description "Keeps its name, its sentence, its owner and how it runs (#56, Settings)."
      require_atomic? false

      accept [
        :name,
        :max_run_seconds,
        :remind_after_minutes,
        :card_wait_hours,
        :tell_owner,
        :max_parallel_runs,
        :step_retries,
        :keep_days
      ]

      argument :description, :string, constraints: [max_length: 200]

      argument :owner_id, :uuid do
        description "Who owns it from now on; they must hold a role in its project."
      end

      validate attribute_does_not_equal(:state, :archived)
      validate one_of(:remind_after_minutes, [15, 30, 120, 0])
      validate one_of(:card_wait_hours, [1, 4, 24, 72])
      validate one_of(:max_parallel_runs, [1, 5, 20, 100])
      validate one_of(:step_retries, [0, 2, 5])
      validate one_of(:keep_days, [30, 90, 365])
      change Changes.PutSettings
      change Changes.PutOwner
    end

    update :go_live do
      description "Publishes it as a person does from its page: only once its to-do list is done."
      require_atomic? false
      argument :note, :string, constraints: [max_length: 500]
      validate attribute_does_not_equal(:state, :archived)
      validate MishkaAutomation.Resources.Validations.ToDoDone
      change {Changes.Publish, source: :draft}
    end

    create :duplicate do
      description "Makes a copy of a workflow as a draft at level 1: its steps, trigger and settings."
      argument :workflow_id, :uuid, allow_nil?: false
      change Changes.Duplicate
      change relate_actor(:created_by, allow_nil?: true)

      emit MishkaAutomation.Signals, :level_changed,
        fields: [workflow_id: :id],
        values: [by_id: actor(:id)]
    end
  end

  policies do
    policy action(:duplicate) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor}
    end

    policy action([:update_settings, :go_live]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher}
    end
  end

  calculations do
    calculate :to_do,
              {:array, :struct},
              MishkaAutomation.Resources.Calculations.ToDo do
      public? true
      constraints items: [instance_of: MishkaAutomation.Workflow.ToDo]
      description "What it still needs before it is published (`MishkaAutomation.Workflow.ToDo`)."
    end
  end

  aggregates do
    exists :tried_in_sandbox, :runs do
      public? true
      filter expr(sandbox == true)
      multitenancy :bypass
      authorize? false
      description "Whether a sandbox run of it ever started."
    end
  end

  attributes do
    attribute :max_run_seconds, :integer do
      public? true
      constraints min: 0, max: 2_592_000

      description "How long a run may take, up to 30 days; empty takes the site's, `0` is no limit."
    end

    attribute :remind_after_minutes, :integer do
      public? true
      constraints min: 0, max: 10_080

      description "When the people who answer its cards are reminded; empty for the site's, `0` never."
    end

    attribute :card_wait_hours, :integer do
      allow_nil? false
      public? true
      default 24
      constraints min: 1, max: 720
      description "How long one of its cards waits for an answer."
    end

    attribute :card_then, :atom do
      allow_nil? false
      public? true
      default :stop
      constraints one_of: [:stop, :next, :owner]
      description "When a card waited its time: stop the run, ask the next person, or the owner."
    end

    attribute :tell_owner, :atom do
      allow_nil? false
      public? true
      default :admin
      constraints one_of: [:admin, :email, :chat]
      description "How its owner hears about failures and held runs."
    end

    attribute :max_parallel_runs, :integer do
      allow_nil? false
      public? true
      default 5
      constraints min: 1, max: 100
      description "Its runs at the same time; more wait in a queue."
    end

    attribute :step_retries, :integer do
      allow_nil? false
      public? true
      default 2
      constraints min: 0, max: 5
      description "How many more times a failed step that is safe to repeat is tried."
    end

    attribute :keep_days, :integer do
      allow_nil? false
      public? true
      default 90
      constraints min: 1, max: 365
      description "How long the records of its runs are kept."
    end
  end
end
