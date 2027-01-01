# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Finding do
  @moduledoc """
  One thing a check found on a live step (#337): what it said, where, on which work, how often, and
  whether it is new or known.

  **What makes it the same one** is its `mark`: the work it is about, its check, its place and its
  text, with numbers and spaces made equal (`MishkaAutomation.Evals.Findings.mark/3`). Work that is
  written anew each run (a draft) is that run's own, so what a check finds there is new every time. A
  record of the CMS a step read or changed lasts (`lasting`), so the same problem of the same post is
  one finding, however often it is met.

    * **New** (`seen: :new`): its check keeps the step from going on, as it says it does.
    * **Known** (`:known`): it is in the list and stops nothing, until it gets worse (more of it in the
      same place, or a larger measure). A person marks it so, with why (`known`), or it was there
      before its check was (`known_by` empty).

  What a check of security found (`security`) is never waved through by one person: `ask_known` puts
  the reason on a card for the workflow's owner, whoever asked can't answer it, and it stops its run
  until somebody else agrees.

  It is over (`state: :over`) once its work has it no more (`:fixed`), a person let the run go on with
  it (`:let_through`) or stopped the run (`:stopped`). What a person marked as known of a run's own
  work stays known, with why, who and when, also after the run: only a finding nobody judged ends with
  it. One that is over is kept, so Checks and learning still says what was repaired.

  A repaired one that led to a lesson names what that lesson rests on (`evidence`), its newest repair, and so does one
  a person wrote a lesson from (`MishkaAutomation.Learning.Evidence.tie/2`, #423).

  Only the engine writes one (`note`, `MishkaAutomation.Evals.Findings`), never of a sandbox run. Who may
  read its workflow reads it, and who may publish that workflow marks it. A run's own goes with the run.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [
      MishkaAutomation.Resources.Fragments.WorkflowRecordPolicies,
      MishkaAutomation.Resources.Fragments.FindingAdmin
    ]

  alias MishkaAutomation.Resources.Calculations.{FindingLesson, FindingRepair}
  alias MishkaAutomation.Resources.Changes.{AskKnown, KnowFinding, LessonOfFinding}
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @people [
    :know,
    :master_know,
    :block_again,
    :master_block_again,
    :ask_known,
    :master_ask_known
  ]
  @engine [:note, :over, :agreed, :asked_of_run, :run_stopped, :tie]
  @lessons [:write_lesson, :master_write_lesson]
  @writers ["admin:dashboard:automation:knowledge:write", "admin:api:automation:knowledge:write"]
  @live [:queued, :running, :waiting]
  @noted [
    :mark,
    :subject,
    :lasting,
    :check,
    :check_name,
    :kind,
    :pack,
    :asked_in,
    :security,
    :when_fails,
    :verdict,
    :said,
    :place,
    :about,
    :times,
    :measure,
    :seen,
    :known_times,
    :known_measure,
    :known_why,
    :run_id,
    :last_run_id,
    :workflow_id,
    :step_id,
    :step_name
  ]

  postgres do
    table "mishka_automation_findings"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :run, on_delete: :delete
      reference :last_run, on_delete: :nilify
      reference :known_by, on_delete: :nilify
      reference :asked_by, on_delete: :nilify
      reference :evidence, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id, :seen, :last_at], where: "state = 'open'", all_tenants?: true
      index [:last_run_id, :step_id], all_tenants?: true
      index [:site_id, :subject], all_tenants?: true
      index [:site_id, :last_at], all_tenants?: true
      index [:asked_in], using: "gin", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], all_tenants?: true
      index [:known_by_id], where: "known_by_id IS NOT NULL", all_tenants?: true
      index [:asked_by_id], where: "asked_by_id IS NOT NULL", all_tenants?: true
      index [:evidence_id], where: "evidence_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "What the checks of workflows found, and whether each is new or known. Filter by `seen` (`new`, `known`), `state` (`open`, `over`), `check` or `workflow_id`."
      primary? true

      pagination keyset?: true,
                 offset?: true,
                 countable: true,
                 default_limit: 50,
                 max_page_size: 200,
                 required?: false
    end

    read :rows do
      description "What the checks found, the newest first, a page at a time: the table of Checks and learning. Those that stand, or by `seen` the `new` and `known` ones of them, the `fixed` ones, those that `ended` another way, or `any`, over ones too. `check` and `pack` are of `asked_in`."
      argument :seen, :atom, constraints: [one_of: [:new, :known, :fixed, :ended, :any]]
      argument :check, :string, constraints: [max_length: 260]
      argument :pack, :string, constraints: [max_length: 120]
      argument :workflow_id, :uuid
      argument :run_id, :uuid
      argument :q, :string, constraints: [max_length: 120]
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare MishkaAutomation.Resources.Preparations.FindingRows
    end

    read :master_rows do
      description "What the checks of every site found, the newest first, a page at a time, by `seen` as `rows`: a master on All sites."
      multitenancy :bypass
      argument :seen, :atom, constraints: [one_of: [:new, :known, :fixed, :ended, :any]]
      argument :check, :string, constraints: [max_length: 260]
      argument :pack, :string, constraints: [max_length: 120]
      argument :workflow_id, :uuid
      argument :run_id, :uuid
      argument :q, :string, constraints: [max_length: 120]
      validate {TenantContext, require_master: true}
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare MishkaAutomation.Resources.Preparations.FindingRows
    end

    read :master_read do
      description "The findings of every site, whatever became of them: what a master on All sites counts."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      pagination keyset?: true, offset?: true, required?: false
    end

    create :note do
      description "The engine writes what a check found of a live step, one row for each problem."
      upsert? true
      upsert_identity :one_per_mark
      accept @noted
      change set_attribute(:state, :open)
      change set_attribute(:over_why, nil)
      change set_attribute(:over_at, nil)
      change set_attribute(:last_at, &DateTime.utc_now/0)
    end

    read :asked_of_run do
      description "The findings of a run that wait for a second person, the ones `:run_cancelled` ends."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id) and state == :open and not is_nil(asked_by_id))
      pagination keyset?: true, required?: false
    end

    update :run_stopped do
      description "Its run was cancelled (`:run_cancelled`): it is over, and the card that asks a second person about it ends."
      require_atomic? false
      accept []
      change set_attribute(:state, :over)
      change set_attribute(:over_why, :stopped)
      change set_attribute(:over_at, &DateTime.utc_now/0)
      change set_attribute(:asked_why, nil)
      change set_attribute(:asked_by_id, nil)

      change after_action(fn _changeset, finding, _context ->
               :ok = AskKnown.ended([finding], :stopped)
               {:ok, finding}
             end)
    end

    update :over do
      description "The engine says that a finding is over, and why."
      accept [:over_why]
      change set_attribute(:asked_why, nil)
      change set_attribute(:asked_by_id, nil)
      change set_attribute(:state, :over)
      change set_attribute(:over_at, &DateTime.utc_now/0)
    end

    update :tie do
      description "Names the lesson it led to, by what that lesson rests on: the lesson writer's own, or a lesson a person wrote from it."
      accept [:evidence_id]
    end

    update :write_lesson do
      description "Keeps a lesson in the person's own words from a finding of their own site, for the step it was met in. It waits until somebody approves it."
      require_atomic? false
      accept []
      argument :text, :string, allow_nil?: false, constraints: [min_length: 10, max_length: 300]
      validate {TenantContext, require_master: false}
      change LessonOfFinding
    end

    update :master_write_lesson do
      description "Keeps a lesson in a master's own words from a finding of any site, for that site."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :text, :string, allow_nil?: false, constraints: [min_length: 10, max_length: 300]
      validate {TenantContext, require_master: true}
      change LessonOfFinding
    end

    update :know do
      description "Marks a finding as known, with why, so it stops nothing until it gets worse. One of a security check is refused: `ask_known` asks its owner."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: false}
      change KnowFinding
    end

    update :master_know do
      description "Marks a finding of any site as known, with why: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :why, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: true}
      change KnowFinding
    end

    update :block_again do
      description "Makes a known finding new again, so its check keeps its step from going on."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {KnowFinding, back: true}
    end

    update :master_block_again do
      description "Makes a known finding of any site new again: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      change {KnowFinding, back: true}
    end

    update :ask_known do
      description "Asks the workflow's owner to agree that a finding of a security check is known, with why, on a card in Decisions. Whoever asks can't answer it."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: false}
      change AskKnown
    end

    update :master_ask_known do
      description "Asks the owner of a workflow of any site to agree that a security finding is known: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :why, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: true}
      change AskKnown
    end

    update :agreed do
      description "The card of `ask_known` was answered: a yes makes the finding known, a no leaves it new."
      require_atomic? false
      accept []
      argument :yes, :boolean, allow_nil?: false
      change {KnowFinding, card: true}
    end
  end

  policies do
    bypass [
      action([:asked_of_run, :run_stopped]),
      signal_in(MishkaAutomation.Engine.Signals, :run_cancelled)
    ] do
      authorize_if always()
    end

    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@engine) do
      forbid_if always()
    end

    policy action(@people) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher, through: [:workflow]}
    end

    # Who may read the finding and write in Knowledge.
    policy action(@lessons) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action(@lessons) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}
    end

    policy action(@people ++ @lessons) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:finding"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :mark, :string do
      allow_nil? false
      public? true
      constraints max_length: 64

      description "What makes it the same finding: its work, its check, its place and its text, as one hash."
    end

    attribute :subject, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "The work it is about: `run:<id>:<step>`, or `record:<id>` for one that lasts."
    end

    attribute :lasting, :boolean, allow_nil?: false, public?: true, default: false

    attribute :check, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
    end

    attribute :check_name, :string do
      allow_nil? false
      public? true
      constraints max_length: 160
      description "The name of its check as the step's list has it."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :rule
      constraints one_of: [:rule, :verifier, :judge]
    end

    attribute :pack, :string, public?: true, constraints: [max_length: 120]

    attribute :asked_in, {:array, :string} do
      allow_nil? false
      public? true
      default []
      constraints items: [max_length: 260]

      description "The packs it was asked for and its entry in each, such as `content` and `content/text.alt_text`; `step/` and its key for a check of the step's own."
    end

    attribute :security, :boolean do
      allow_nil? false
      public? true
      default false
      description "A check of security found it: it takes two people to mark it as known."
    end

    attribute :when_fails, :atom do
      allow_nil? false
      public? true
      default :hold
      constraints one_of: [:hold, :ask, :note]
    end

    attribute :verdict, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:fail, :no_result]
    end

    attribute :said, :string do
      allow_nil? false
      public? true
      constraints max_length: 500
    end

    attribute :place, :string, public?: true, constraints: [max_length: 300]

    attribute :about, :string do
      public? true
      constraints max_length: 200
      description "The record it is about, by its title; nil for a run's own work."
    end

    attribute :times, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1
      description "How often it stood in the work when it was last read."
    end

    attribute :measure, :float, public?: true

    attribute :seen, :atom do
      allow_nil? false
      public? true
      default :new
      constraints one_of: [:new, :known]
    end

    attribute :known_times, :integer, public?: true
    attribute :known_measure, :float, public?: true
    attribute :known_why, :string, public?: true, constraints: [max_length: 200]
    attribute :known_at, :utc_datetime_usec, public?: true

    attribute :asked_why, :string do
      public? true
      constraints max_length: 200
      description "Why somebody asked to mark it as known, while the owner's card waits."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :open
      constraints one_of: [:open, :over]
    end

    attribute :over_why, :atom do
      public? true
      constraints one_of: [:fixed, :let_through, :stopped]
    end

    attribute :over_at, :utc_datetime_usec, public?: true

    attribute :step_id, :string, allow_nil?: false, public?: true, constraints: [max_length: 40]
    attribute :step_name, :string, public?: true, constraints: [max_length: 160]

    attribute :last_at, :utc_datetime_usec, allow_nil?: false, public?: true

    timestamps(public?: true)
  end

  relationships do
    belongs_to :run, MishkaAutomation.Run do
      public? true
      read_action :read_any
      description "The run whose own work it is about; nil for a record that lasts."
    end

    belongs_to :last_run, MishkaAutomation.Run do
      public? true
      read_action :read_any
      description "The run that met it last."
    end

    belongs_to :workflow, MishkaAutomation.Workflow do
      allow_nil? false
      public? true
      read_action :read_any
    end

    belongs_to :known_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who marked it as known; nil when it was there before its check."
    end

    belongs_to :asked_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
    end

    belongs_to :evidence, MishkaAutomation.LessonEvidence do
      public? true
      description "What the lesson it led to rests on: its newest repair, or the finding itself."
    end

    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :run_cancelled, :run_stopped, read_action: :asked_of_run, args: [:run_id]
    end
  end

  calculations do
    calculate :stands,
              :boolean,
              expr(state == :open and (lasting or run.state in ^@live or not is_nil(known_at))) do
      public? true

      description "It is open, and its work is still there: a run's own is over with the run, unless a person marked it as known."
    end

    calculate :ended,
              :boolean,
              expr(not stands and (state == :open or over_why != :fixed)) do
      public? true

      description "Nothing repaired it, and it stands no more: a person let it through, or its run ended."
    end

    calculate :keeps,
              :boolean,
              expr(stands and seen == :new and when_fails != :note and last_run.state == :waiting) do
      public? true
      description "It keeps the run that met it from going on."
    end

    calculate :lesson_id, :uuid, expr(evidence.note_id) do
      public? true

      description "The lesson it led to, which who may read it reads as a note (`MishkaAutomation.Learning.FindingLessons`)."
    end

    calculate :lesson, :map, FindingLesson do
      description "The lesson it led to, for who may read it: a page's own."
    end

    calculate :repair, :map, FindingRepair do
      public? true

      description "What its check said in each round of the run that met it last (`rounds`), and the round that passed (`passed_in`)."
    end
  end

  identities do
    identity :one_per_mark, [:mark]
  end
end
