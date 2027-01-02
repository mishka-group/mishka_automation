# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalRun do
  @moduledoc """
  One run of a `MishkaAutomation.EvalSuite` (#69, #328): why it ran, who asked, who it read as,
  what was tested (`version`, a fingerprint, the `model` it ran on, and what its subject says
  `about` it), the counts, and how it ended; each example's own is a `MishkaAutomation.EvalResult`.
  No column belongs to one subject: what a subject measures of its own is in `report`, one entry
  for each `MishkaAutomation.Evals.Report`, and what the run means for a change that waits is in
  `gates`, one for each `MishkaAutomation.Evals.Gate`.

  ## Its life

    * `:running` while its examples run: `done` counts the ones that have a result;
    * `:done` once every one ran: its counts, whether it `passed` the suite's bar, its reports and
      gates. Only a done run is what the next one is compared with (`against_id`) and what the
      suite's page says;
    * `:stopped` when a person stopped it, or what it tests changed while it ran;
    * `:failed` when it could not run or go on;
    * `:apart` once the one example it was asked to try again has its result ("Run it again" on a
      case): it says nothing of the suite, opens no gate and is never compared with.

  A stopped or failed run keeps the results it has, says how far it came, and never opens a gate.

  ## Its counts

  `cases` ran; `no_result` of them could not be judged and are no failures, but the run `passed`
  only when it reaches the bar whatever they would have given; `passing` ones passed on every try,
  and `unsteady` ones on some only. Beside the run it is compared with,
  `worse` broke and `better` were fixed. `reused` ones did not change and kept a verdict of a run
  before, the oldest of `reused_from`. `under_bar` says that the examples it could judge are under
  the bar, which a run with no result at all never is. A run that reached what one run of its suite
  may cost (`cap`) ran the examples that did not pass last time first, then the newest: `left_out`
  counts those it did not try, which are no part of its `cases`, and it passes only when it reaches
  the bar whatever they would have given.

  A run that a full run of the site asked names it in `full_run_id` (`MishkaAutomation.EvalFullRun`),
  whose numbers are the sums of its runs.

  Written only by the suite's run (`MishkaAutomation.Evals.Runner`), but for `:stop`, a person's.
  Whoever reads the suite reads its runs; whoever changes the suite stops one. Changes are
  broadcast on `automation:eval_run:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.EvalRunAdmin]

  alias MishkaAutomation.Evals
  alias MishkaAutomation.Resources.Checks.{EvalReach, Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @numbers [:cases, :passing, :worse, :better, :unsteady, :no_result, :reused, :reused_from]

  postgres do
    table "mishka_automation_eval_runs"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :suite, on_delete: :delete
      reference :by, on_delete: :nilify
      reference :reader, on_delete: :nilify
      reference :against, on_delete: :nilify
      reference :full_run, on_delete: :nilify
    end

    custom_indexes do
      index [:suite_id, :finished_at], all_tenants?: true
      index [:inserted_at]

      index [:suite_id],
        where: "state = 'running'",
        all_tenants?: true,
        name: "mishka_automation_eval_runs_running_index"

      index [:against_id], where: "against_id IS NOT NULL", all_tenants?: true
      index [:full_run_id], where: "full_run_id IS NOT NULL", all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:reader_id], where: "reader_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The runs of the suites of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :everywhere do
      description "The runs a person may read, of every site for a master on All sites: what the Evals page counts."
      multitenancy :allow_global
      pagination offset?: true, required?: false
    end

    read :of_suite do
      description "The runs of one suite, newest first, a page at a time: the Runs tab."
      argument :suite_id, :uuid, allow_nil?: false
      filter expr(suite_id == ^arg(:suite_id))
      prepare build(sort: [inserted_at: :desc], load: [:by_text, :subject])
      pagination offset?: true, countable: true, default_limit: 12, required?: false
    end

    create :begin do
      description "Starts a run of a suite: the suite's run's own."

      accept [
        :suite_id,
        :why,
        :by_id,
        :reader_id,
        :version,
        :model,
        :about,
        :asked_for,
        :against_id,
        :tries,
        :bar,
        :cap,
        :cases,
        :full_run_id
      ]

      change set_attribute(:state, :running)
      change set_attribute(:started_at, &DateTime.utc_now/0)
    end

    update :progress do
      description "Keeps how many of a running run's examples have a result: the suite's run's own."
      accept [:done, :cases]
      change filter(expr(state == :running))
    end

    update :finish do
      description "Keeps a run's counts, reports and gates once its examples ran: the suite's run's own."
      accept @numbers ++ [:done, :passed, :report, :gates, :cost, :unpriced, :ms, :left_out]
      change filter(expr(state == :running))
      change set_attribute(:state, :done)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :finish_apart do
      description "Keeps the counts of a run that is not its suite's own result, of one example or of what a person tries before they use it: the suite's run's own."
      accept @numbers ++ [:done, :passed, :report, :gates, :cost, :unpriced, :ms, :left_out]
      change filter(expr(state == :running))
      change set_attribute(:state, :apart)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :published do
      description "Makes the run of a draft its suite's own result, once that draft is live: a publish's own, and a skill's go live."
      accept []
      change filter(expr(state == :apart and why in ["publish", "model", "skill"]))
      change set_attribute(:state, :done)
    end

    update :fail do
      description "Keeps why a run could not run: the suite's run's own."
      accept [:failure, :gates, :ms]
      change filter(expr(state == :running))
      change set_attribute(:state, :failed)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :halt do
      description "Ends a running run early, with why and what ran until then: the suite's run's own."
      accept [:failure, :gates, :passing, :unsteady, :no_result, :cost, :unpriced, :ms]
      change filter(expr(state == :running))
      change set_attribute(:state, :stopped)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :stop do
      description "Stops a running run of a suite of the person's own site; the examples that ran keep their result, and it opens no gate."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change Evals.Stop
    end

    update :master_stop do
      description "Stops a running run of a suite of any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Evals.Stop
    end
  end

  policies do
    policy action([:begin, :progress, :finish, :finish_apart, :published, :fail, :halt]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {EvalReach, of: :run}
    end

    policy action_type(:read) do
      authorize_if expr(is_nil(suite.workflow_id))
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:suite, :workflow]}
    end

    policy action([:stop, :master_stop]) do
      authorize_if {EvalReach, of: :run, write: true}
    end

    policy action([:stop, :master_stop]) do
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
    prefix "automation:eval_run"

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

    attribute :why, :string do
      allow_nil? false
      public? true
      constraints max_length: 40

      description "What started it: `hand`, `changes`, `settings`, `night`, or a reason of its subject (`MishkaAutomation.Evals.why/2` has the words)."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :running
      constraints one_of: [:running, :done, :apart, :stopped, :failed]
    end

    attribute :version, :string do
      public? true
      constraints max_length: 200

      description "What was tested, as a fingerprint its subject makes: two runs of one version tested the same thing."
    end

    attribute :model, :string do
      public? true
      constraints max_length: 200
      description "The model it ran on, nil when it needed none."
    end

    attribute :about, :map do
      allow_nil? false
      public? true
      default %{}

      description "What its subject says of what was tested: for Knowledge, `mode` (`words` or `hybrid`), `space_id` and `reranker`."
    end

    attribute :asked_for, :map do
      allow_nil? false
      public? true
      default %{}
      description "What it was asked to try in place of what is live."
    end

    attribute :tries, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1, max: 5
      description "How often each example was tried; it passes when every try passes."
    end

    attribute :bar, :integer, allow_nil?: false, public?: true, default: 90

    attribute :cap, :decimal do
      public? true
      constraints min: 0

      description "What it may cost at most, in US dollars: its suite's as it began; nil for no cap."
    end

    attribute :left_out, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "How many examples it did not try, since its cap was reached."
    end

    attribute :cases, :integer, allow_nil?: false, public?: true, default: 0

    attribute :done, :integer do
      allow_nil? false
      public? true
      default 0
      description "How many of its examples have a result so far."
    end

    attribute :passing, :integer, allow_nil?: false, public?: true, default: 0
    attribute :worse, :integer, allow_nil?: false, public?: true, default: 0
    attribute :better, :integer, allow_nil?: false, public?: true, default: 0
    attribute :unsteady, :integer, allow_nil?: false, public?: true, default: 0
    attribute :no_result, :integer, allow_nil?: false, public?: true, default: 0

    attribute :reused, :integer do
      allow_nil? false
      public? true
      default 0
      description "How many did not change and kept a verdict from before."
    end

    attribute :reused_from, :utc_datetime_usec do
      public? true
      description "When the oldest of those verdicts was given."
    end

    attribute :passed, :boolean do
      public? true

      description "Whether it reached the bar whatever the examples with no result would have given."
    end

    attribute :report, :map do
      allow_nil? false
      public? true
      default %{}

      description "The numbers each `MishkaAutomation.Evals.Report` kept of it, by the report's key."
    end

    attribute :gates, :map do
      allow_nil? false
      public? true
      default %{}

      description "What each `MishkaAutomation.Evals.Gate` said of it, by the gate's key: `said` (`open`, `warn`, `stop`, `not_checked`) and `why`."
    end

    attribute :failure, :string do
      public? true
      constraints max_length: 500
      description "Why it could not run, or ended early."
    end

    attribute :ms, :integer, public?: true

    attribute :cost, :decimal do
      public? true

      description "What its tries and its checks cost, as they said; nil when none said."
    end

    attribute :unpriced, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether a call of one of its tries has no full price, so `cost` is less than it cost."
    end

    attribute :started_at, :utc_datetime_usec, public?: true
    attribute :finished_at, :utc_datetime_usec, public?: true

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

    belongs_to :suite, MishkaAutomation.EvalSuite do
      allow_nil? false
      public? true
      read_action :everywhere
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who asked it; nil when the system did."
    end

    belongs_to :reader, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who it read as."
    end

    belongs_to :against, MishkaAutomation.EvalRun do
      public? true

      description "The run it is compared with: the newest one of its suite that was done when it began."
    end

    belongs_to :full_run, MishkaAutomation.EvalFullRun do
      public? true
      description "The full run of the site it is one of, nil for a run of its own."
    end

    has_many :results, MishkaAutomation.EvalResult do
      public? true
      destination_attribute :run_id
    end
  end

  calculations do
    calculate :by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :by_id} do
      description "Who started it by hand, as the reader may read them; nil for nobody."
    end

    calculate :under_bar,
              :boolean,
              expr(cases > no_result and passing * 100 < bar * (cases - no_result)) do
      public? true
      description "Whether the examples that gave a result are under its bar."
    end

    calculate :replaced,
              :boolean,
              expr(
                exists(
                  MishkaAutomation.EvalRun,
                  suite_id == parent(suite_id) and full_run_id == parent(full_run_id) and
                    why != "fallback" and id > parent(id)
                )
              ) do
      public? true

      description "Whether its suite began again in the same full run, since what it tests changed meanwhile."
    end

    calculate :ran,
              :integer,
              expr(if state == :stopped, do: done, else: cases) do
      public? true

      description "How many of its examples were tried: those that ran before it was stopped, else all it counts."
    end

    calculate :subject, :string, expr(suite.subject) do
      public? true
      description "What its suite tests: the key of a `MishkaAutomation.Evals.Subject`."
    end
  end
end
