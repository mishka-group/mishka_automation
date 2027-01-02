# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalSuite do
  @moduledoc """
  A set of examples with known answers for one thing that is tested, on one site (the Evals
  boards, #43 and #69): what it proves, its bar (the share of examples that must pass), what a
  failure stops, when it runs, and who it reads as. Its examples are `MishkaAutomation.EvalCase`,
  its runs `MishkaAutomation.EvalRun` with one `MishkaAutomation.EvalResult` per example.

  What it tests is its `subject`, the key of a `MishkaAutomation.Evals.Subject`, and nothing here
  belongs to one of them (#328): `MishkaAutomation.Evals` asks its runs and
  `MishkaAutomation.Evals.Runner` runs them for every subject alike. It is listed under a `part`,
  one of the nine of #69 (`steps`, `tools`, `bots`, `knowledge`, `hub`, `coding`, `checks`,
  `builder`, `safety`). Its `kind` says where it comes from (#329):

    * `:part`, the one a subject has on each site. Knowledge's (`knowledge.search`, #242) is the
      first.
    * `:workflow`, the one a workflow with an AI step has (`workflow.steps`), from the day it is
      there and gone with it.
    * `:made`, one a person made on the Evals page (`:make`), with examples of their own, and may
      remove (`:remove`). A subject's sources ship their examples to its `:part` suite alone.

  A workflow's suite rests while its workflow is archived (`rests?`): it is not on the Evals page nor in
  its sums, no full run or night takes it, and asking it is refused. Restoring the workflow brings it
  back as it was.

  The first two are made by `MishkaAutomation.Evals.Provide` when Evals is read.

  ## When it runs

  A run is asked (`asked_at`, with `asked_why` and what it was asked to try in `asked_for`) and its
  `:run` job (queue `knowledge_eval`) runs it; asking again while one waits changes nothing, so a
  burst is one run (debounced, `MishkaAutomation.Evals.settings/0`). A run that begins takes the
  ask, so one asked while another runs is run after it. One job a suite at a time: it works at
  most one slice (`MishkaAutomation.Engine.Limits`) and comes back for the rest, and a job that
  died goes on where it was. It is asked:

    * by a person (`:ask`, Run it now), who becomes its reader when it has none;
    * after `after_changes` changes of what it tests (`:changed`, for Knowledge the notes its
      memories gained, counted by the index job);
    * by its part, for a reason of its own (`:asked`): for Knowledge, before a new embedding space
      goes live and after a new model went live;
    * when the settings it reads with changed since its last run (`:settings_changed`, as a node
      starts), unless it runs only by hand (`runs_on: :hand`);
    * as one of a full run of the site (`MishkaAutomation.EvalFullRun`, named in `full_run_id`): by
      hand on the Evals page, or at night. `:nightly` starts those of the sites whose night it is
      (`MishkaAutomation.Evals.Night`), looked at each hour.

  ## Who reads and writes

  The site (tenant) first, then `MishkaAutomation.Resources.Checks.EvalReach`: whoever reads the part
  a suite belongs to reads the suite. The part's managers change its settings and ask a run, and
  so does a person who may write Evals and read the part; each write has its `master_` twin (ADR
  0027). A workflow's suite is read by whoever sees the workflow and changed by whoever edits it.
  The rest is the system's. A run reads as its `reader`, so it finds what that person may find and
  nothing more.

  Changes are broadcast on `automation:eval_suite:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.EvalSuiteAdmin]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.{Sealed, Why}
  alias MishkaAutomation.Resources.Changes.EvalAskedFor
  alias MishkaAutomation.Resources.Checks.{EvalReach, Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @parts [:steps, :tools, :bots, :knowledge, :hub, :coding, :checks, :builder, :safety]
  @order Enum.map(@parts, &to_string/1)
  @settings [:name, :proves, :bar, :stops, :runs_on, :after_changes, :tries, :cap]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @writes [
    :to_run,
    :make,
    :master_make,
    :remove,
    :master_remove,
    :configure,
    :master_configure,
    :ask,
    :master_ask
  ]
  @system [
    :engine_read,
    :provide,
    :provide_workflow,
    :asked,
    :unasked,
    :changed,
    :begun,
    :run,
    :run_failed,
    :nightly,
    :settings_changed
  ]

  @doc "The parts a suite may belong to (#69)."
  @spec parts() :: [atom()]
  def parts, do: @parts

  postgres do
    table "mishka_automation_eval_suites"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :reader, on_delete: :nilify
      reference :asked_by, on_delete: :nilify
      reference :workflow, on_delete: :delete
      reference :full_run, on_delete: :nilify
    end

    custom_indexes do
      index [:asked_at], where: "asked_at IS NOT NULL", all_tenants?: true
      index [:reader_id], where: "reader_id IS NOT NULL", all_tenants?: true
      index [:asked_by_id], where: "asked_by_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:full_run_id], where: "full_run_id IS NOT NULL", all_tenants?: true
      index [:inserted_at]
    end

    identity_wheres_to_sql one_subject: "kind = 'part'", one_workflow: "kind = 'workflow'"
  end

  oban do
    triggers do
      trigger :run do
        action :run
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not is_nil(asked_at) or exists(runs, state == :running))
        queue(:knowledge_eval)
        scheduler_queue(:automation)
        worker_priority(5)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        timeout &MishkaAutomation.Engine.Limits.job_timeout/1
        on_error :run_failed

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Evals.Workers.Run)
        scheduler_module_name(MishkaAutomation.Evals.Schedulers.Run)
      end
    end

    scheduled_actions do
      schedule :nightly, "17 * * * *" do
        action :nightly
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Evals.Workers.Nightly)
      end

      schedule :settings_changed, "@reboot" do
        action :settings_changed
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Evals.Workers.Settings)
      end
    end
  end

  actions do
    read :read do
      description "The eval suites of the person's own site: what each proves, its bar and when it runs."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_subject do
      description "The suite of one subject (`knowledge.search`) of the person's own site, with its newest finished run."
      get? true
      argument :subject, :string, allow_nil?: false
      filter expr(subject == ^arg(:subject) and kind == :part)
      prepare build(load: [:reader_text, :cases_count, :current_run, :last_run])
    end

    read :everywhere do
      description "The suites a person may read, of every site for a master on All sites: the suite of a run on the Evals page."
      multitenancy :allow_global
      pagination offset?: true, required?: false
    end

    read :shown do
      description "One suite as its page shows it, by its `id` or as the first one of a `part`, with its newest finished run."
      get? true
      argument :id, :uuid
      argument :part, :atom, constraints: [one_of: @parts]
      multitenancy :allow_global

      filter expr(
               (not is_nil(^arg(:id)) and id == ^arg(:id)) or
                 (is_nil(^arg(:id)) and kind == :part and part == ^arg(:part))
             )

      prepare build(
                sort: [inserted_at: :asc],
                limit: 1,
                load: [
                  :site,
                  :reader_text,
                  :shown_name,
                  :unready,
                  :could_not,
                  :cases_count,
                  :worn_count,
                  :current_run,
                  :alone_run,
                  :last_run
                ]
              )
    end

    read :overview do
      description "The suites a person may read, a page at a time, those of the parts first, with how each one's last runs went: the Evals page."
      argument :view, :atom, constraints: [one_of: [:parts, :failing, :plugins, :workflows]]
      argument :search, :string, constraints: [max_length: 120]
      argument :parts, {:array, :atom}, constraints: [items: [one_of: @parts]]
      multitenancy :allow_global
      prepare MishkaAutomation.Resources.Preparations.EvalSuiteList

      pagination offset?: true,
                 countable: true,
                 default_limit: 20,
                 max_page_size: 60,
                 required?: false
    end

    read :to_run do
      description "The suites of the installed `subjects` a person may run that have an example: what \"Run every suite\" runs."
      argument :subjects, {:array, :string}, allow_nil?: false, default: []
      filter expr(subject in ^arg(:subjects) and exists(cases, true) and not rests?)

      prepare build(select: [:id, :site_id, :subject, :part, :name, :kind])
    end

    read :engine_read do
      description "The triggers' read: every site's suites when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :provide do
      description "Makes the suite of a subject on a site once, with its first settings; a second call keeps the first: the system's own."
      accept [:subject, :part, :name, :proves, :stops, :runs_on, :cap]
      upsert? true
      upsert_identity :one_subject
      upsert_fields []
      change set_attribute(:kind, :part)
    end

    create :provide_workflow do
      description "Makes the suite of a workflow with an AI step once, named after it; a second call keeps the first: the system's own."
      accept [:subject, :part, :name, :proves, :stops, :workflow_id]
      upsert? true
      upsert_identity :one_workflow
      upsert_fields []
      change set_attribute(:kind, :workflow)
    end

    create :make do
      description "Makes a suite of one's own on the person's own site (New suite): what it proves, its bar and when it runs, empty or with the examples of another suite of the same subject. It warns only, and runs as them."
      accept [:subject, :tests, :name, :proves, :bar, :runs_on, :cap]
      argument :copy_of, :uuid
      validate {TenantContext, require_master: false}
      change Evals.Made
    end

    create :master_make do
      description "Makes a suite of one's own on the site a master names."
      accept [:site_id, :subject, :tests, :name, :proves, :bar, :runs_on, :cap]
      argument :copy_of, :uuid
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Evals.Made
    end

    destroy :remove do
      description "Removes a suite a person made on their own site, with its examples and its runs; the suite of a part or of a workflow stays."
      require_atomic? false
      validate {TenantContext, require_master: false}

      validate attribute_equals(:kind, :made),
        message: "Only a suite a person made can be removed."
    end

    destroy :master_remove do
      description "Removes a suite a person made, of any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite

      validate attribute_equals(:kind, :made),
        message: "Only a suite a person made can be removed."
    end

    update :configure do
      description "Changes what the suite of the person's own site proves, its bar, what a failure stops, when it runs, and whether it reads as them."
      require_atomic? false
      accept @settings
      argument :read_as_me, :boolean, default: false
      validate {TenantContext, require_master: false}
      validate MishkaAutomation.Resources.Validations.SuiteStops
      change relate_actor(:reader), where: [argument_equals(:read_as_me, true)]
    end

    update :master_configure do
      description "Changes a suite of any site: a master."
      require_atomic? false
      accept @settings
      argument :read_as_me, :boolean, default: false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate MishkaAutomation.Resources.Validations.SuiteStops
      change relate_actor(:reader), where: [argument_equals(:read_as_me, true)]
    end

    update :ask do
      description "Asks a run of the suite of the person's own site now (Run it now), of its one example `case_id` (Run it again), of its workflow's draft before a publish (`draft`), or of its workflow on another model of the site (`model`, a model's id; `job` for the steps of one job alone, `case_id` for one example alone), or of it with a version of a skill that is not live yet (`skill`, its name, and `skill_version`); it reads as them when it reads as nobody yet."
      require_atomic? false
      accept []
      argument :case_id, :uuid
      argument :draft, :boolean, default: false
      argument :model, :uuid
      argument :job, :string, constraints: [max_length: 80]
      argument :skill, :string, constraints: [max_length: 40]
      argument :skill_version, :integer, constraints: [min: 1]
      validate {TenantContext, require_master: false}
      change Evals.Ask
    end

    update :master_ask do
      description "Asks a run of a suite of any site now, of its one example `case_id`, of its workflow's draft (`draft`), on another model (`model`, `job`), or with a skill's draft (`skill`, `skill_version`): a master."
      require_atomic? false
      accept []
      argument :case_id, :uuid
      argument :draft, :boolean, default: false
      argument :model, :uuid
      argument :job, :string, constraints: [max_length: 80]
      argument :skill, :string, constraints: [max_length: 40]
      argument :skill_version, :integer, constraints: [min: 1]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Evals.Ask
    end

    update :take_check do
      description "Adds the check of one kind of problem to the examples made from the runs of a suite of the person's own site, or notes that they want none (`check` empty)."
      require_atomic? false
      accept []
      argument :problem, :string, allow_nil?: false, constraints: [max_length: 120]
      argument :check, :map
      validate {TenantContext, require_master: false}
      change Evals.TakeCheck
    end

    update :master_take_check do
      description "Adds the check of one kind of problem to the examples made from the runs of a suite of any site, or notes that none is wanted: a master."
      require_atomic? false
      accept []
      argument :problem, :string, allow_nil?: false, constraints: [max_length: 120]
      argument :check, :map
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Evals.TakeCheck
    end

    update :asked do
      description "Asks a run for a reason the system names (`hand`, `changes`, `settings`, `night`, or one of its part's own), with what to try in `for`; on one site when a tenant is given, on every site at night and as a node starts: the system's own."
      multitenancy :allow_global
      accept []
      argument :why, :string, allow_nil?: false, constraints: [max_length: 40]
      argument :for, :map
      argument :full_run_id, :uuid
      argument :by_id, :uuid

      change atomic_update(
               :full_run_id,
               expr(if is_nil(^arg(:full_run_id)), do: full_run_id, else: ^arg(:full_run_id))
             )

      change atomic_update(
               :asked_by_id,
               expr(if is_nil(^arg(:by_id)), do: asked_by_id, else: ^arg(:by_id))
             )

      change atomic_update(
               :reader_id,
               expr(if is_nil(reader_id), do: ^arg(:by_id), else: reader_id)
             )

      change atomic_update(:asked_at, expr(if is_nil(asked_at), do: now(), else: asked_at))

      change atomic_update(
               :asked_why,
               expr(
                 if is_nil(asked_at) or asked_why == "case" or ^arg(:why) == "model",
                   do: ^arg(:why),
                   else: asked_why
               )
             )

      change {EvalAskedFor, do: :set}
    end

    update :unasked do
      description "Takes back the ask of a full run that was stopped before this suite's turn: the full run's own."
      accept []
      change set_attribute(:asked_at, nil)
      change set_attribute(:asked_why, nil)
      change set_attribute(:full_run_id, nil)
    end

    update :changed do
      description "Counts one more change of what it tests, and asks a run once they reach `after_changes`: its part's own."
      accept []
      change atomic_update(:changes_since, expr(changes_since + 1))

      change atomic_update(
               :asked_at,
               expr(
                 if is_nil(asked_at) and runs_on != :hand and changes_since + 1 >= after_changes,
                   do: now(),
                   else: asked_at
               )
             )

      change atomic_update(
               :asked_why,
               expr(
                 if is_nil(asked_at) and runs_on != :hand and changes_since + 1 >= after_changes,
                   do: "changes",
                   else: asked_why
               )
             )
    end

    update :begun do
      description "Takes the ask a run began for, and the changes counted until then; an ask made since stays: the suite's run's own."
      accept [:settings_key]
      argument :at, :utc_datetime_usec
      argument :changes, :integer, default: 0
      argument :full_run_id, :uuid

      change atomic_update(
               :full_run_id,
               expr(if full_run_id == ^arg(:full_run_id), do: nil, else: full_run_id)
             )

      change atomic_update(:asked_why, expr(if asked_at == ^arg(:at), do: nil, else: asked_why))
      change {EvalAskedFor, do: :take}
      change atomic_update(:asked_at, expr(if asked_at == ^arg(:at), do: nil, else: asked_at))

      change atomic_update(
               :changes_since,
               expr(
                 if changes_since > ^arg(:changes),
                   do: changes_since - ^arg(:changes),
                   else: 0
               )
             )
    end

    update :run do
      description "Runs the examples of the suite as its reader and keeps the run and each one's result, a slice at a time: its job's own."
      require_atomic? false
      transaction? false
      accept []
      change Evals.Runner
    end

    update :run_failed do
      description "Keeps that a run could not go on once its job stopped after its tries: its job's own."
      require_atomic? false
      accept []
      argument :error, :term
      change Evals.Failed
    end

    action :nightly do
      description "Starts the full run of each site whose night it is, of its suites that run each night: its schedule's own."

      run fn _input, _context ->
        Evals.FullRuns.nights(DateTime.utc_now())
      end
    end

    action :settings_changed do
      description "Asks a run of every suite whose last run read with other settings, or was made of another version of a package, as a node starts: its schedule's own."

      run fn _input, _context ->
        :ok = Evals.ask_settings()
        Evals.AfterChange.updated()
      end
    end
  end

  policies do
    bypass [action(@system), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {EvalReach, of: :suite}
    end

    policy action_type(:read) do
      authorize_if expr(is_nil(workflow_id))
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}
    end

    policy action(@writes) do
      authorize_if {EvalReach, of: :suite, write: true}
    end

    policy action(@writes) do
      authorize_if expr(is_nil(workflow_id))
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor, through: [:workflow]}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:eval_suite"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
    publish_all :destroy, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :subject, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 120
      description "What it tests: the key of a `MishkaAutomation.Evals.Subject`."
    end

    attribute :tests, :string do
      public? true
      constraints min_length: 1, max_length: 400

      description "What of its subject one a person made is of, as the subject names it (`c:MishkaAutomation.Evals.Subject.things/2`): a tool, a prompt."
    end

    attribute :part, :atom do
      allow_nil? false
      public? true
      constraints one_of: @parts
      description "The part of Automation it is listed under (#69)."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :part
      constraints one_of: [:part, :workflow, :made]

      description "The suite a subject comes with, a workflow's, or one made by hand on Evals."
    end

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 80
    end

    attribute :proves, :string do
      public? true
      constraints max_length: 200
      description "One sentence shown under its name."
    end

    attribute :bar, :integer do
      allow_nil? false
      public? true
      default 90
      constraints min: 1, max: 100
      description "The share of its cases, in percent, that must pass."
    end

    attribute :tries, :integer do
      public? true
      constraints min: 1, max: 5

      description "How often each example is tried in a run; as often as its subject says when empty."
    end

    attribute :cap, :decimal do
      public? true
      default Decimal.new("0.5")
      constraints min: 0

      description "What one run may cost at most, in US dollars, half a dollar until it is set; no cap when empty. A run at its cap leaves the rest of its examples out and says so."
    end

    attribute :stops, :atom do
      allow_nil? false
      public? true
      default :nothing
      constraints one_of: [:nothing, :space, :publish, :level, :prompt, :everything]

      description "What a failure stops: nothing (it warns), a new embedding space going live, a publish, a level raise, a prompt version, or all of them."
    end

    attribute :runs_on, :atom do
      allow_nil? false
      public? true
      default :always
      constraints one_of: [:always, :change, :hand]

      description "When it runs by itself: on every change and each night, on every change, or only by hand (and before a new space goes live)."
    end

    attribute :after_changes, :integer do
      allow_nil? false
      public? true
      default 10
      constraints min: 1, max: 10_000

      description "How many changes of what it tests it waits for before it runs again: for Knowledge, notes gained."
    end

    attribute :changes_since, :integer do
      allow_nil? false
      public? true
      default 0
      description "The changes counted since its last run."
    end

    attribute :asked_at, :utc_datetime_usec do
      public? true
      description "When a run was asked that has not started yet."
    end

    attribute :asked_why, :string do
      public? true
      constraints max_length: 40

      description "Why it was asked: `hand`, `changes`, `settings`, `night`, or a reason of its part (`MishkaAutomation.Evals.why/2` has the words)."
    end

    attribute :asked_for, :map do
      public? true

      description "What the asked run is to try in place of what is live: for Knowledge, `%{\"space_id\" => ...}`."
    end

    attribute :settings_key, :string do
      public? true
      constraints max_length: 64

      description "The settings its last run read with (`MishkaAutomation.Evals.Subject`, `settings_key/0`)."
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

    belongs_to :reader, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who its runs read as."
    end

    belongs_to :asked_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
    end

    belongs_to :workflow, MishkaAutomation.Workflow do
      public? true

      description "The workflow whose AI steps it tests, for one of kind `:workflow`, or whose prompt one a person made is of."
    end

    belongs_to :full_run, MishkaAutomation.EvalFullRun do
      public? true
      description "The full run that asked its next run."
    end

    has_many :cases, MishkaAutomation.EvalCase do
      public? true
      read_action :everywhere
      destination_attribute :suite_id
      description "The examples that run and count: neither removed nor marked as wrong."
      filter expr(is_nil(removed_at) and is_nil(wrong_at))
    end

    has_many :runs, MishkaAutomation.EvalRun do
      public? true
      destination_attribute :suite_id
    end

    has_one :last_run, MishkaAutomation.EvalRun do
      public? true
      read_action :everywhere
      destination_attribute :suite_id
      from_many? true
      filter expr(state == :done)
      sort finished_at: :desc
      description "Its newest finished run: what its button and pill say."
    end

    has_one :alone_run, MishkaAutomation.EvalRun do
      public? true
      read_action :everywhere
      destination_attribute :suite_id
      from_many? true
      filter expr(state == :apart and why == "case")
      sort finished_at: :desc
      description "The newest run of one example by itself, which is no result of the suite."
    end

    has_one :newest_run, MishkaAutomation.EvalRun do
      public? true
      read_action :everywhere
      destination_attribute :suite_id
      from_many? true
      filter expr(state == :done or (state == :failed and why not in ^Why.aside()))
      sort finished_at: :desc
      description "Its newest run that nobody stopped, whether it finished or could not run."
    end

    has_many :recent_runs, MishkaAutomation.EvalRun do
      public? true
      read_action :everywhere
      destination_attribute :suite_id

      filter expr(
               state == :done or
                 (state in [:failed, :stopped] and why not in ^Why.aside())
             )

      sort finished_at: :desc
      limit 14
      description "Its last fourteen runs that ended, newest first: the bars of its row."
    end

    has_one :current_run, MishkaAutomation.EvalRun do
      public? true
      read_action :everywhere
      destination_attribute :suite_id
      from_many? true
      filter expr(state == :running)
      sort started_at: :desc
      description "The run that runs now, if one does."
    end
  end

  calculations do
    calculate :reader_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :reader_id} do
      description "The person it reads as, as the one who looks may read them; nil for nobody."
    end

    calculate :shown_name,
              :string,
              expr(if kind == :workflow, do: workflow.name, else: name) do
      public? true
      description "Its name, or its workflow's as it is now."
    end

    calculate :rests?,
              :boolean,
              expr(not is_nil(workflow_id) and workflow.state == :archived) do
      public? true
      description "Whether it rests, since its workflow is archived."
    end

    calculate :place,
              :integer,
              expr(
                cond do
                  exists(cases, true) and
                      (newest_run.state == :failed or last_run.under_bar or last_run.worse > 0) ->
                    -1

                  kind == :made ->
                    0

                  kind == :workflow ->
                    100

                  true ->
                    fragment("array_position(?::text[], ?::text)", ^@order, part)
                end
              ) do
      public? true

      description "Where it stands on the Evals page: one with examples whose newest run could not run, is under its bar or got worse, one a person made, a part's, then a workflow's."
    end

    calculate :could_not,
              :string,
              expr(
                if newest_run.state == :failed and exists(cases, true),
                  do: newest_run.failure,
                  else: nil
              ) do
      public? true

      description "Why its newest run could not run, nil when it ran or has no example: what it said before is not checked now."
    end

    calculate :unready, :map, MishkaAutomation.Resources.Calculations.EvalUnready do
      public? true
      description "What its examples wait for on its site, nil when they can be checked."
    end
  end

  aggregates do
    count :cases_count, :cases do
      public? true
      description "Its examples."
    end

    count :worn_count, :cases do
      public? true
      filter expr(held and decisions >= ^Sealed.most())
      description "Its held-back examples that decided too often to stay a secret."
    end

    max :cases_changed_at, :cases, :updated_at do
      public? true
      description "When one of its examples was last written or changed."
    end

    count :shipped_count, :cases do
      public? true
      filter expr(origin == :plugin)
      description "Its examples a plugin ships."
    end

    first :shipped_by, :cases, :source do
      public? true
      filter expr(origin == :plugin)
      sort source: :asc
      description "The source of those, the first by name when there are several."
    end
  end

  identities do
    identity :one_subject, [:subject], where: expr(kind == :part)
    identity :one_workflow, [:workflow_id], where: expr(kind == :workflow)
  end
end
