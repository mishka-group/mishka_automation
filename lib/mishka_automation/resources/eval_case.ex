# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalCase do
  @moduledoc """
  One case of a `MishkaAutomation.EvalSuite` (#69): its name, its input, what is expected, who
  grades it, where it comes from, and whether it is held back.

  For the Knowledge suite (#242) the input is `%{"question" => ...}`, asked of `memory_id` (or of
  every memory its reader reads when none is named, or of the memories of a linked `source`), and
  `expect` lists the notes or records that must come back, each a map of one of `note_id`,
  `record_id`, `item_id`, `title`, `address` or `slug` (the last part of a linked record's
  address). The grader `:rule` passes a case when an expected one is among the first `within`
  hits (3 unless named). Stage 9 (#25) adds `:judge` and `:verifier` and their own inputs.

  `origin` says where a case comes from: written by a person (`:hand`), shipped by a plugin on
  `"knowledge:eval:cases"` (`:plugin`, kept in step by `MishkaAutomation.Knowledge.Eval`, which
  adds, changes and removes them as the plugins answer), or made from a run (`:run`, Stage 9). A
  person adds, changes and removes the cases written by hand; a plugin's case can only be held
  back (`held`), never changed or removed by hand. A held-back case still runs and counts; it is
  never shown to a lesson or a prompt proposal (Stage 9).

  The site first, then the suite's permissions (`MishkaAutomation.EvalSuite`); every write a
  person makes has its `master_` twin. Changes are broadcast on
  `automation:eval_case:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.EvalCaseAdmin]

  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaAutomation.Resources.Validations.EvalCaseOnSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @readers [
    "admin:dashboard:automation:knowledge",
    "admin:api:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory",
    "admin:dashboard:automation:knowledge:share",
    "admin:api:automation:knowledge:share"
  ]
  @managers [
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory"
  ]
  @fields [:name, :input, :expect, :within, :held, :memory_id]
  @people [
    :add,
    :master_add,
    :edit,
    :master_edit,
    :hold,
    :master_hold,
    :remove,
    :master_remove
  ]

  @doc """
  Which cases the Cases tab shows, from its address's word: `"failing"`, `"passing"` or `"held"`,
  every case for anything else.
  """
  @spec shown(String.t() | nil) :: :all | :failing | :passing | :held
  def shown("failing"), do: :failing
  def shown("passing"), do: :passing
  def shown("held"), do: :held
  def shown(_all), do: :all

  postgres do
    table "mishka_automation_eval_cases"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :suite, on_delete: :delete
      reference :memory, on_delete: :delete
    end

    custom_indexes do
      index [:suite_id, :name], all_tenants?: true
      index [:memory_id], where: "memory_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The cases of the suites of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_suite do
      description "The cases of one suite, a page at a time, with each one's newest result: the Cases tab."
      argument :suite_id, :uuid, allow_nil?: false
      argument :filter, :atom, constraints: [one_of: [:all, :failing, :passing, :held]]
      argument :search, :string, constraints: [max_length: 120]
      filter expr(suite_id == ^arg(:suite_id))
      prepare MishkaAutomation.Resources.Preparations.EvalCaseList
      pagination offset?: true, countable: true, default_limit: 12, required?: false
    end

    create :add do
      description "Adds a case written by hand to a suite of the person's own site."
      accept [:suite_id | @fields]
      validate {TenantContext, require_master: false}
      validate EvalCaseOnSite
      change set_attribute(:origin, :hand)
    end

    create :master_add do
      description "Adds a case written by hand to a suite of the site a master names."
      accept [:suite_id, :site_id | @fields]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate EvalCaseOnSite
      change set_attribute(:origin, :hand)
    end

    create :ship do
      description "Adds or changes a case a plugin ships, by its name; its held-back choice stays the person's: the eval's own."
      accept [:suite_id, :name, :input, :expect, :within, :memory_id, :source, :held]
      upsert? true
      upsert_identity :one_name
      upsert_fields [:input, :expect, :within, :memory_id, :source]
      upsert_condition expr(origin == :plugin)
      change set_attribute(:origin, :plugin)
    end

    update :edit do
      description "Changes a case written by hand of the person's own site."
      require_atomic? false
      accept @fields
      validate {TenantContext, require_master: false}

      validate attribute_equals(:origin, :hand),
        message: "A case a plugin ships can only be held back."

      validate EvalCaseOnSite
    end

    update :master_edit do
      description "Changes a case written by hand of any site: a master."
      require_atomic? false
      accept @fields
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite

      validate attribute_equals(:origin, :hand),
        message: "A case a plugin ships can only be held back."

      validate EvalCaseOnSite
    end

    update :hold do
      description "Holds a case of the person's own site back, or uses it for training again: a plugin's case too."
      accept [:held]
      validate {TenantContext, require_master: false}
    end

    update :master_hold do
      description "Holds a case of any site back, or uses it for training again: a master."
      require_atomic? false
      accept [:held]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
    end

    destroy :remove do
      description "Removes a case written by hand from a suite of the person's own site; its past results keep its name."
      require_atomic? false
      validate {TenantContext, require_master: false}

      validate attribute_equals(:origin, :hand),
        message: "A case a plugin ships can only be held back."
    end

    destroy :master_remove do
      description "Removes a case written by hand of any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite

      validate attribute_equals(:origin, :hand),
        message: "A case a plugin ships can only be held back."
    end

    destroy :unship do
      description "Removes a plugin's case its plugin no longer ships: the eval's own."
      require_atomic? false
    end
  end

  policies do
    bypass action([:ship, :unship]) do
      authorize_if always()
    end

    policy action([:ship, :unship]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action(@people) do
      authorize_if {AccessPermissions, permissions: @managers}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:eval_case"

    publish_all :create, [:site_id, "changed"]
    publish_all :update, [:site_id, "changed"]
    publish_all :destroy, [:site_id, "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 120
      description "What the case is about, shown in lists and reports."
    end

    attribute :input, :map do
      allow_nil? false
      public? true
      default %{}
      description "What the part is handed: for Knowledge, `%{\"question\" => ...}`."
    end

    attribute :expect, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "What must come back: for Knowledge, the notes or records, each by `note_id`, `record_id`, `item_id`, `title`, `address` or `slug`."
    end

    attribute :grader, :atom do
      allow_nil? false
      public? true
      default :rule
      constraints one_of: [:rule, :judge, :verifier]

      description "Who decides whether it passed: plain code, a model reading rules, or something real run."
    end

    attribute :within, :integer do
      allow_nil? false
      public? true
      default 3
      constraints min: 1, max: 10
      description "The rule of Knowledge: an expected one is among the first this many hits."
    end

    attribute :origin, :atom do
      allow_nil? false
      public? true
      default :hand
      constraints one_of: [:hand, :plugin, :run]
    end

    attribute :source, :string do
      public? true
      constraints max_length: 120

      description "The linked source whose memories a plugin's case asks, when it names no memory."
    end

    attribute :held, :boolean do
      allow_nil? false
      public? true
      default false

      description "Held back: it runs and counts, and is never shown to a lesson or a prompt proposal."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :suite, MishkaAutomation.EvalSuite, allow_nil?: false, public?: true

    belongs_to :memory, MishkaAutomation.KnowledgeMemory do
      public? true
      description "The memory a Knowledge case asks; every memory its reader reads when nil."
    end

    has_one :last_result, MishkaAutomation.EvalResult do
      public? true
      destination_attribute :case_id
      from_many? true
      sort inserted_at: :desc
      description "Its result in the newest run that ran it."
    end
  end

  identities do
    identity :one_name, [:suite_id, :name]
  end
end
