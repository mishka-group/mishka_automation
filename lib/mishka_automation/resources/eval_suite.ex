# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalSuite do
  @moduledoc """
  A set of cases with known answers for one part that uses search or a model, on one site (the
  Evals boards, #43 and #69): what it proves, its bar (the share of cases that must pass), what a
  failure stops, when it runs, and who it reads as. Its cases are
  `MishkaAutomation.EvalCase`, its runs `MishkaAutomation.EvalRun` with one
  `MishkaAutomation.EvalResult` per case.

  The part is one of the nine of #69 (`steps`, `tools`, `bots`, `knowledge`, `hub`, `coding`,
  `checks`, `builder`, `safety`); a site has at most one suite of each (`kind: :part`). Stage 9
  (#25) adds the suites of workflows and the ones made by hand, the judge and verifier graders,
  and the Models tab; Knowledge's suite (#242) is the first, run by
  `MishkaAutomation.Knowledge.Eval`.

  ## When it runs

  A run is asked (`asked_at`, `asked_why`, and the embedding space to try in `asked_space_id`)
  and its `:run` job (queue `knowledge_eval`) runs it; asking again while one waits changes
  nothing, so a burst is one run (debounced, `MishkaAutomation.Knowledge.Eval.settings/0`). One
  job a suite at a time: a run asked while one runs is run after it. It is asked:

    * by a person (`:ask`, Run it now), who becomes its reader when it has none;
    * after its part's memories gained `after_notes` notes (`:noted`, the index job's own);
    * before a new embedding space goes live, on that space (the swap waits for it,
      `MishkaAutomation.Knowledge.Embedding`), and after a new model went live without it;
    * when the search settings changed since its last run (`:settings_changed`, as a node
      starts), and each night (`:nightly`), unless it runs only by hand (`runs_on: :hand`).

  ## Who reads and writes

  The site (tenant) first, then its permissions: whoever reads Knowledge reads its suite, its
  cases and its runs; a person who manages Knowledge's memories
  (`admin:dashboard:automation:knowledge:memory`) changes its settings and asks a run, each with
  its `master_` twin (ADR 0027). The rest is the system's. A run reads as its `reader`, so it is
  found what that person may find and nothing more (`MishkaAutomation.Knowledge.Reader`).

  Changes are broadcast on `automation:eval_suite:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @parts [:steps, :tools, :bots, :knowledge, :hub, :coding, :checks, :builder, :safety]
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
  @settings [:name, :proves, :bar, :stops, :runs_on, :after_notes]
  @system [:engine_read, :provide, :asked, :noted, :run, :run_failed, :nightly, :settings_changed]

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
    end

    custom_indexes do
      index [:asked_at], where: "asked_at IS NOT NULL", all_tenants?: true
      index [:reader_id], where: "reader_id IS NOT NULL", all_tenants?: true
      index [:asked_by_id], where: "asked_by_id IS NOT NULL", all_tenants?: true
    end

    identity_wheres_to_sql one_part: "kind = 'part'"
  end

  oban do
    triggers do
      trigger :run do
        action :run
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not is_nil(asked_at))
        queue(:knowledge_eval)
        scheduler_queue(:automation)
        worker_priority(5)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :run_failed

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.Eval)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.Eval)
      end
    end

    scheduled_actions do
      schedule :nightly, "17 2 * * *" do
        action :nightly
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Knowledge.Workers.EvalNightly)
      end

      schedule :settings_changed, "@reboot" do
        action :settings_changed
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Knowledge.Workers.EvalSettings)
      end
    end
  end

  actions do
    read :read do
      description "The eval suites of the person's own site: what each proves, its bar and when it runs."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_part do
      description "The suite of one part of the person's own site, with its newest finished run."
      get? true
      argument :part, :atom, allow_nil?: false, constraints: [one_of: @parts]
      filter expr(part == ^arg(:part) and kind == :part)
      prepare build(load: [:reader, :cases_count, :current_run, last_run: [:by]])
    end

    read :engine_read do
      description "The triggers' read: every site's suites when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :provide do
      description "Makes the suite of a part on a site once, with its first settings; a second call keeps the first: the system's own."
      accept [:part, :name, :proves, :stops]
      upsert? true
      upsert_identity :one_part
      upsert_fields []
      change set_attribute(:kind, :part)
    end

    update :configure do
      description "Changes what the suite of the person's own site proves, its bar, what a failure stops, when it runs, and whether it reads as them."
      require_atomic? false
      accept @settings
      argument :read_as_me, :boolean, default: false
      validate {TenantContext, require_master: false}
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
      change relate_actor(:reader), where: [argument_equals(:read_as_me, true)]
    end

    update :ask do
      description "Asks a run of the suite of the person's own site now (Run it now); it reads as them when it reads as nobody yet."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change MishkaAutomation.Knowledge.Eval.Ask
    end

    update :master_ask do
      description "Asks a run of a suite of any site now: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change MishkaAutomation.Knowledge.Eval.Ask
    end

    update :asked do
      description "Asks a run for a reason the system names (by hand for a test, notes, a space, a model, the settings, the night): the system's own."
      accept []

      argument :why, :atom,
        allow_nil?: false,
        constraints: [one_of: [:hand, :notes, :space, :model, :settings, :night]]

      argument :space_id, :uuid

      change atomic_update(:asked_at, expr(if is_nil(asked_at), do: now(), else: asked_at))
      change atomic_update(:asked_why, expr(if is_nil(asked_at), do: ^arg(:why), else: asked_why))

      change atomic_update(
               :asked_space_id,
               expr(if is_nil(^arg(:space_id)), do: asked_space_id, else: ^arg(:space_id))
             )
    end

    update :noted do
      description "Counts one more note its part's memories gained, and asks a run once they reach `after_notes`: the index job's own."
      accept []
      change atomic_update(:notes_since, expr(notes_since + 1))

      change atomic_update(
               :asked_at,
               expr(
                 if is_nil(asked_at) and runs_on != :hand and notes_since + 1 >= after_notes,
                   do: now(),
                   else: asked_at
               )
             )

      change atomic_update(
               :asked_why,
               expr(
                 if is_nil(asked_at) and runs_on != :hand and notes_since + 1 >= after_notes,
                   do: :notes,
                   else: asked_why
               )
             )
    end

    update :run do
      description "Runs the cases of the suite as its reader and keeps the run and each case's result: its job's own."
      require_atomic? false
      transaction? false
      accept []
      change MishkaAutomation.Knowledge.Eval
    end

    update :run_failed do
      description "Keeps why a run's job stopped after its tries, and stops asking: its job's own."
      require_atomic? false
      accept []
      argument :error, :term
      change MishkaAutomation.Knowledge.Eval.Failed
    end

    action :nightly do
      description "Asks the nightly run of every suite that does not run only by hand: its schedule's own."

      run fn _input, _context ->
        MishkaAutomation.Knowledge.Eval.ask_all(:night)
      end
    end

    action :settings_changed do
      description "Asks a run of every suite whose last run read with other search settings, as a node starts: its schedule's own."

      run fn _input, _context ->
        MishkaAutomation.Knowledge.Eval.ask_all(:settings)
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
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action([:configure, :master_configure, :ask, :master_ask]) do
      authorize_if {AccessPermissions, permissions: @managers}
    end

    policy action_type([:read, :update]) do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:eval_suite"

    publish_all :create, [:site_id, "changed"]
    publish_all :update, [:site_id, "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :part, :atom do
      allow_nil? false
      public? true
      constraints one_of: @parts
      description "The part it proves (#69)."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :part
      constraints one_of: [:part, :workflow, :made]

      description "A part's suite, a workflow's, or one made by hand on Evals (the last two with Stage 9)."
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

    attribute :after_notes, :integer do
      allow_nil? false
      public? true
      default 10
      constraints min: 1, max: 10_000
      description "How many notes its part's memories gain before it runs again."
    end

    attribute :notes_since, :integer do
      allow_nil? false
      public? true
      default 0
      description "The notes gained since its last run."
    end

    attribute :asked_at, :utc_datetime_usec do
      public? true
      description "When a run was asked that has not started yet."
    end

    attribute :asked_why, :atom do
      public? true
      constraints one_of: [:hand, :notes, :space, :model, :settings, :night]
    end

    attribute :asked_space_id, :uuid do
      public? true
      description "The embedding space the asked run tries, before it goes live."
    end

    attribute :settings_key, :string do
      public? true
      constraints max_length: 64

      description "The search settings its last run read with (`MishkaAutomation.Knowledge.Eval.settings_key/0`)."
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

    has_many :cases, MishkaAutomation.EvalCase do
      public? true
      destination_attribute :suite_id
    end

    has_many :runs, MishkaAutomation.EvalRun do
      public? true
      destination_attribute :suite_id
    end

    has_one :last_run, MishkaAutomation.EvalRun do
      public? true
      destination_attribute :suite_id
      from_many? true
      filter expr(state == :done)
      sort finished_at: :desc
      description "Its newest finished run: what its button and pill say."
    end

    has_one :current_run, MishkaAutomation.EvalRun do
      public? true
      destination_attribute :suite_id
      from_many? true
      filter expr(state == :running)
      sort started_at: :desc
      description "The run that runs now, if one does."
    end
  end

  aggregates do
    count :cases_count, :cases do
      public? true
      description "Its cases."
    end
  end

  identities do
    identity :one_part, [:part], where: expr(kind == :part)
  end
end
