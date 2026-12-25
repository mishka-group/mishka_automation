# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Version do
  @moduledoc """
  One published version of a workflow: its number, the built `MishkaAutomation.Workflow.Definition`
  as stored JSON (`Definition.dump/1`), with the Builder's groups and pipes beside the compiled
  steps and edges, the note written when it was published, who published it,
  the counts the Workflows page shows, and what each start needs (`needs`,
  `MishkaAutomation.Engine.Needs`). A version never changes, but for that last, which is asked again
  when an extension adds a reason to wait; a run is pinned to the version it started on (ADR 0004).

  It is made only by publishing or restoring a `MishkaAutomation.Workflow`: its own `:create` is
  refused to everyone, and the workflow's actions make it inside their own transaction.

  A version that takes a share of the runs beside the live one (`candidate`, #342) is made by
  `MishkaAutomation.VersionShare` and has its number from then on; the publish that makes it live only says so
  (`:go_live`).

  A new version is broadcast on `automation:version:<workflow_id>:published`, after the
  transaction commits, and on `automation:version:<site_id>:created` (`automation:version:created`
  for a master on All sites), which the builder's Versions table follows.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [GuardedStruct.AshResource],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [
      MishkaAutomation.Resources.Fragments.WorkflowRecordPolicies,
      MishkaAutomation.Resources.Fragments.VersionTable
    ]

  alias MishkaAutomation.Resources.Changes

  postgres do
    table "mishka_automation_versions"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :workflow, on_delete: :delete
      reference :site, on_delete: :delete
      reference :published_by, on_delete: :nilify
    end

    custom_indexes do
      index [:workflow_id], all_tenants?: true
      index [:published_by_id], all_tenants?: true

      index [:published_at],
        name: "mishka_automation_versions_anyway_index",
        where: "evals->>'anyway' IS NOT NULL",
        all_tenants?: true
    end
  end

  guardedstruct do
    auto_wire true

    field :definition, :map,
      struct: MishkaAutomation.Workflow.Definition,
      doc:
        "Built with `MishkaAutomation.Workflow.Definition.builder/1`; a draft that does not build is refused."

    field :note, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=500])"
  end

  actions do
    defaults [:read]

    read :read_any do
      description "Reads a version of any site: a workflow's live one, for a master on All sites."
      multitenancy :bypass
    end

    read :for_workflow do
      description "One workflow's versions, the newest first."
      argument :workflow_id, :uuid, allow_nil?: false
      filter expr(workflow_id == ^arg(:workflow_id))
      prepare build(sort: [number: :desc])
    end

    create :create do
      description "Made only by a workflow's publish or restore."
      accept [:workflow_id, :number, :definition, :note, :published_by_id, :evals]
      change Changes.VersionCounts
    end

    create :create_candidate do
      description "Made only by a share of the runs: a version that is not live."
      accept [:workflow_id, :number, :definition, :published_by_id, :evals]
      change set_attribute(:candidate, true)
      change Changes.VersionCounts
    end

    update :go_live do
      description "Made live by a publish of what it holds."
      accept [:note, :published_by_id, :evals]
      change set_attribute(:candidate, false)
      change set_attribute(:published_at, &DateTime.utc_now/0)
    end

    update :keep_needs do
      description "The engine: what its starts need, asked again since the installed reasons to wait changed."
      accept [:needs]
    end
  end

  policies do
    bypass [action_type(:read), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    bypass [action(:keep_needs), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:create, :create_candidate, :go_live, :keep_needs]) do
      forbid_if always()
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:version"

    publish :create, [:workflow_id, "published"]
    publish :go_live, [:workflow_id, "published"]
    publish_all :create, [[nil, :site_id], "created"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :number, :integer do
      allow_nil? false
      public? true
      constraints min: 1
    end

    attribute :definition, :map do
      allow_nil? false
      public? true

      description "The built definition, as `MishkaAutomation.Workflow.Definition.dump/1` gives it."
    end

    attribute :note, :string do
      public? true
      constraints max_length: 500
    end

    attribute :step_count, :integer, allow_nil?: false, default: 0, public?: true
    attribute :ai_step_count, :integer, allow_nil?: false, default: 0, public?: true
    attribute :tool_count, :integer, allow_nil?: false, default: 0, public?: true

    attribute :evals, :map do
      public? true

      description "What its examples said before it was published (`MishkaAutomation.Evals.Publish.kept/2`): `said`, `why`, the counts, the run, the first examples that got worse (`worst`) and the reason it was published anyway; nil when none was asked."
    end

    attribute :needs, :map do
      description "What each of its starts surely needs, by the start's key, and the keys of the reasons that were asked (`MishkaAutomation.Engine.Needs.of_version/2`); nil until it was asked."
    end

    attribute :candidate, :boolean do
      allow_nil? false
      public? true
      default false

      description "It was never live: it takes, or took, a share of the runs beside the live version (`MishkaAutomation.VersionShare`)."
    end

    create_timestamp :published_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :workflow, MishkaAutomation.Workflow do
      allow_nil? false
      public? true
    end

    has_one :share, MishkaAutomation.VersionShare do
      public? true
      description "The share of the runs it took before it was live, if any."
    end

    belongs_to :published_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  calculations do
    calculate :shares,
              :integer,
              expr(if(workflow.candidate_version_id == id, do: workflow.candidate_share)) do
      public? true

      description "On how many of a hundred new runs it answers beside the live version; nil when on none."
    end

    calculate :changes,
              {:array, :map},
              MishkaAutomation.Resources.Calculations.VersionChanges do
      public? true

      description "What changed against the version before: `%{kind: :steps_added | :steps_removed | :steps_changed | :trigger_changed | :pipes_changed | :settings_changed | :about_changed, count: n}`."
    end

    calculate :published_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :published_by} do
      public? true
      description "Who published it as the reader may see them, a master's included."
    end
  end

  identities do
    identity :unique_number, [:workflow_id, :number]
  end
end
