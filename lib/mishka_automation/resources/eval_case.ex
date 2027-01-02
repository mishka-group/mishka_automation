# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalCase do
  @moduledoc """
  One example of a `MishkaAutomation.EvalSuite` (#69, #328): its name, the `input` its suite's
  subject is handed, what a good answer has (`expect`), where it comes from, and whether it is held
  back.

  `expect` is a list of `%{"check" => key, "options" => map, "must" => boolean}`: each names a
  check (`MishkaAutomation.Evals.Grader`) with its own options, and `must` says a change that breaks
  it is stopped. Beside one that must pass, one that need not is only told: it never fails the example
  (`MishkaAutomation.Evals.Verdict.counting/1`). What fits is decided when it is saved (`MishkaAutomation.Evals.Expectations`): the
  subject checks the input and each check its options, so a run meets no example it cannot read
  but one whose check or subject went away since. For Knowledge the input is
  `%{"question" => ...}`, asked of `"memory_id"` (or of every memory its reader reads when none is
  named, or of the memories of a linked `"source"`), and its check `knowledge.found_within`.

  `origin` says where it comes from: written by a person (`:hand`), offered by a source
  (`:plugin`, its key in `source`, `MishkaAutomation.Evals.Source`), kept in step by
  `MishkaAutomation.Evals.Shipped`, or made from a run a person read (`:run`, `MishkaAutomation.Evals.Keep`, #331), without
  its private details; that one goes when its run (`from_run`) goes. A person adds, changes and removes
  the ones written by hand and those made from a run; one a source offers can only be held back (`held`), never changed or
  removed by hand. A held-back example still runs and counts; it is never shown to a lesson or a
  prompt proposal.

  One that says the wrong thing of good work, also a plugin's, can be marked as wrong with the reason
  (`:mark_wrong`, `wrong_at`, `wrong_why`): it stays in the list and is not run and not counted, until somebody says
  that it is right (`:mark_right`) or its source writes it anew. Never one of a suite whose every example must pass
  (`MishkaAutomation.Resources.Validations.EvalCaseMayBeWrong`). A result of a run before stays as it is.

  A removed one leaves every read, count and run at once and stays for the days of
  `MishkaAutomation.Settings.SiteLimits.case_days/1` (`removed_at`), so that Undo (`:bring_back`) finds it
  with its history; then the nightly purge of the results deletes it too
  (`MishkaAutomation.Resources.Actions.PurgeEvalResults`).

  The site first, then `MishkaAutomation.Resources.Checks.EvalReach`: an example holds what the
  part it belongs to holds, so only a person who reads that part reads it. Every write a person
  makes has its `master_` twin. Changes are broadcast on
  `automation:eval_case:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.EvalCaseAdmin]

  alias MishkaAutomation.Evals.Why
  alias MishkaAutomation.Resources.Changes.EvalCaseFits
  alias MishkaAutomation.Resources.Checks.{EvalReach, Master, ProjectRole}
  alias MishkaAutomation.Resources.Validations.EvalCaseMayBeWrong
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @fields [:name, :input, :expect, :held]
  @people [
    :add,
    :master_add,
    :edit,
    :master_edit,
    :hold,
    :master_hold,
    :mark_wrong,
    :master_mark_wrong,
    :mark_right,
    :master_mark_right,
    :fetch_again,
    :master_fetch_again,
    :remove,
    :master_remove,
    :bring_back,
    :master_bring_back
  ]

  @doc """
  Which cases the Cases tab shows, from its address's word: `"failing"`, `"passing"`, `"held"` or `"wrong"`,
  every case for anything else.
  """
  @spec shown(String.t() | nil) :: :all | :failing | :passing | :held | :wrong
  def shown("failing"), do: :failing
  def shown("passing"), do: :passing
  def shown("held"), do: :held
  def shown("wrong"), do: :wrong
  def shown(_all), do: :all

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  postgres do
    table "mishka_automation_eval_cases"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :suite, on_delete: :delete
      reference :from_run, on_delete: :delete
    end

    identity_wheres_to_sql one_name: "removed_at IS NULL"

    custom_indexes do
      index [:suite_id, :name], all_tenants?: true
      index [:site_id, :removed_at], where: "removed_at IS NOT NULL", all_tenants?: true
      index [:from_run_id], where: "from_run_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The cases of the suites of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :everywhere do
      description "The examples a person may read, of every site for a master on All sites: what the Evals page counts."
      multitenancy :allow_global
      pagination offset?: true, required?: false
    end

    read :of_suite do
      description "The cases of one suite, a page at a time, with each one's newest result: the Cases tab."
      argument :suite_id, :uuid, allow_nil?: false
      argument :filter, :atom, constraints: [one_of: [:all, :failing, :passing, :held, :wrong]]
      argument :search, :string, constraints: [max_length: 120]
      filter expr(suite_id == ^arg(:suite_id))
      prepare MishkaAutomation.Resources.Preparations.EvalCaseList
      pagination offset?: true, countable: true, default_limit: 12, required?: false
    end

    read :removed do
      description "The removed cases of a site, for the nightly purge."
      filter expr(not is_nil(removed_at))
    end

    create :add do
      description "Adds a case written by hand to a suite of the person's own site."
      accept [:suite_id | @fields]
      validate {TenantContext, require_master: false}
      change EvalCaseFits
      change set_attribute(:origin, :hand)
    end

    create :master_add do
      description "Adds a case written by hand to a suite of the site a master names."
      accept [:suite_id, :site_id | @fields]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change EvalCaseFits
      change set_attribute(:origin, :hand)
    end

    update :keep_reads do
      description "Keeps the answers of the steps that read outside, so the tries after this one read the same: the suite's run's own."
      accept [:kept]
    end

    update :fetch_again do
      description "Forgets what a case of the person's own site keeps of outside pages and tools; its next run fetches them again."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change set_attribute(:kept, %{})
    end

    update :master_fetch_again do
      description "Forgets what a case of any site keeps of outside pages and tools: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:kept, %{})
    end

    create :copy do
      description "Takes an example of another suite along into a new one, as one written by hand: the suite's making's own."
      accept [:suite_id, :source | @fields]
      change set_attribute(:origin, :hand)
    end

    create :from_run do
      description "Makes an example of a run a person read: what its candidate's `:keep` writes."
      accept [:suite_id, :name, :input, :expect, :held, :kept, :source, :from_run_id]
      change EvalCaseFits
      change set_attribute(:origin, :run)
    end

    update :expect_more do
      description "Adds the check of a kind of problem to an example made from a run: the suite's own (`MishkaAutomation.Evals.Proposals`)."
      require_atomic? false
      accept [:expect]
      change {EvalCaseFits, rests?: true}
    end

    create :ship do
      description "Adds or changes a case a source offers, by its name; its held-back choice stays the person's: the suite's run's own."
      accept [:suite_id, :name, :input, :expect, :source, :held]
      upsert? true
      upsert_identity :one_name
      upsert_fields [:input, :expect, :source, :wrong_at, :wrong_why]
      upsert_condition expr(origin == :plugin)
      change set_attribute(:wrong_at, nil)
      change set_attribute(:wrong_why, nil)
      change set_attribute(:origin, :plugin)
    end

    update :edit do
      description "Changes a case written by hand of the person's own site."
      require_atomic? false
      accept @fields
      validate {TenantContext, require_master: false}

      validate attribute_in(:origin, [:hand, :run]),
        message: "A case a plugin ships can only be held back."

      change EvalCaseFits
    end

    update :master_edit do
      description "Changes a case written by hand of any site: a master."
      require_atomic? false
      accept @fields
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite

      validate attribute_in(:origin, [:hand, :run]),
        message: "A case a plugin ships can only be held back."

      change EvalCaseFits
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

    update :decided do
      description "Counts a decision its held-back answer had a part in (`MishkaAutomation.Evals.Sealed`): the suite's run's own."
      accept []
      change atomic_update(:decisions, expr(decisions + 1))
      # The example itself did not change (`EvalSuite`'s `cases_changed_at`).
      change atomic_update(:updated_at, expr(updated_at))
    end

    update :mark_wrong do
      description "Takes a case of the person's own site out of the runs and the count, with the reason: it says the wrong thing of good work."
      require_atomic? false
      accept [:wrong_why]
      validate {TenantContext, require_master: false}
      validate present(:wrong_why)
      validate EvalCaseMayBeWrong
      change set_attribute(:wrong_at, &DateTime.utc_now/0)
    end

    update :master_mark_wrong do
      description "Takes a case of any site out of the runs and the count, with the reason: a master."
      require_atomic? false
      accept [:wrong_why]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate present(:wrong_why)
      validate EvalCaseMayBeWrong
      change set_attribute(:wrong_at, &DateTime.utc_now/0)
    end

    update :mark_right do
      description "Runs and counts a case of the person's own site again that was marked as wrong."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change set_attribute(:wrong_at, nil)
      change set_attribute(:wrong_why, nil)
    end

    update :master_mark_right do
      description "Runs and counts a case of any site again that was marked as wrong: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:wrong_at, nil)
      change set_attribute(:wrong_why, nil)
    end

    destroy :remove do
      description "Removes a case written by hand from a suite of the person's own site; it is kept for some days, and its past results keep its name."
      require_atomic? false
      soft? true
      change set_attribute(:removed_at, &DateTime.utc_now/0)
      validate {TenantContext, require_master: false}

      validate attribute_in(:origin, [:hand, :run]),
        message: "A case a plugin ships can only be held back."
    end

    destroy :master_remove do
      description "Removes a case written by hand of any site: a master."
      require_atomic? false
      soft? true
      change set_attribute(:removed_at, &DateTime.utc_now/0)
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite

      validate attribute_in(:origin, [:hand, :run]),
        message: "A case a plugin ships can only be held back."
    end

    update :bring_back do
      description "Brings a removed case of the person's own site back, with its history: Undo."
      require_atomic? false
      atomic_upgrade? false
      accept []
      validate {TenantContext, require_master: false}
      change set_attribute(:removed_at, nil)
    end

    update :master_bring_back do
      description "Brings a removed case of any site back: a master."
      require_atomic? false
      atomic_upgrade? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:removed_at, nil)
    end

    destroy :purged do
      description "One slice of the removed cases the purge deletes."
    end

    destroy :unship do
      description "Removes a case its source no longer offers: the suite's run's own."
      require_atomic? false
    end
  end

  policies do
    policy action([
             :copy,
             :from_run,
             :expect_more,
             :ship,
             :unship,
             :keep_reads,
             :decided,
             :removed,
             :purged
           ]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {EvalReach, of: :case}
    end

    policy action_type(:read) do
      authorize_if expr(is_nil(suite.workflow_id))
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:suite, :workflow]}
    end

    policy action(@people) do
      authorize_if {EvalReach, of: :case, write: true}
    end

    policy action(@people) do
      authorize_if expr(is_nil(suite.workflow_id))
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor, through: [:suite, :workflow]}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:eval_case"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
    publish_all :destroy, [[nil, :site_id], "changed"]
  end

  preparations do
    prepare build(filter: expr(is_nil(removed_at))), where: [negate(action_is(:removed))]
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
      description "What the subject is handed: for Knowledge, `%{\"question\" => ...}`."
    end

    attribute :expect, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "What a good answer has: each a map with the `check`'s key, its `options` and whether it `must` pass."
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

      description "The source that offers it, by its key; nil for one written by hand."
    end

    attribute :held, :boolean do
      allow_nil? false
      public? true
      default false

      description "Held back: it runs and counts, and is never shown to a lesson or a prompt proposal."
    end

    attribute :decisions, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0

      description "How many drafts, models and skills it was asked about while it was held back (`MishkaAutomation.Evals.Sealed`)."
    end

    attribute :kept, :map do
      allow_nil? false
      default %{}

      description "What a step that reads outside answered, by the step's key: every try reads this and nothing outside is asked (`MishkaAutomation.Evals.Trial`). Its private details are written over."
    end

    attribute :wrong_at, :utc_datetime_usec do
      public? true
      description "When a person said that the example is wrong; nil for one that counts."
    end

    attribute :wrong_why, :string do
      public? true
      constraints min_length: 5, max_length: 300
      description "What they said is wrong with it."
    end

    attribute :removed_at, :utc_datetime_usec do
      description "When a person removed it; nil for one that is there."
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

    belongs_to :from_run, MishkaAutomation.Run do
      public? true
      description "The run it was made from; nil for one written by hand or offered by a source."
    end

    has_one :last_result, MishkaAutomation.EvalResult do
      public? true
      destination_attribute :case_id
      from_many? true
      filter expr(run.why not in ^Why.aside() or run.state == :done)
      sort inserted_at: :desc

      description "Its newest result, of the version that is live: a draft's counts once it was published."
    end
  end

  calculations do
    calculate :subject, :string, expr(suite.subject) do
      public? true
      description "What its suite tests: the key of a `MishkaAutomation.Evals.Subject`."
    end
  end

  identities do
    identity :one_name, [:suite_id, :name], where: expr(is_nil(removed_at))
  end
end
