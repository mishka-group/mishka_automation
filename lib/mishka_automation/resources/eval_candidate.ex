# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalCandidate do
  @moduledoc """
  A run that may become an example of its workflow's eval suite (#331): a small row that names the run
  and, for one a card's answer made, the card. It copies nothing of either: what it shows is read from
  them (`MishkaAutomation.Evals.OfRun`), and it goes with them.

  `why` says how it came: `:run`, the person asked to read the workflow's runs ("Read your runs");
  `:check`, a check found something in it (`MishkaAutomation.Evals.Candidates.of_finding/2`, #420) or had it repaired
  (`MishkaAutomation.Evals.Source.Repairs`, #423), and `check` names it;
  `:rejected` and `:changes`, a card was refused or sent back because the answer was wrong; `:picked`,
  an approval that fell in the random pick, the only ones a rate may be counted from
  (`MishkaAutomation.Evals.Source.Answers`).

  A person reads it and says what it is: `:keep` makes it an example, `:good` or `:not_good` with what
  was wrong (`problem`, the name of a kind of problem the suite gathers), and `:put_aside` leaves it
  out, because nobody can tell or because it is skipped. A run is one candidate of a suite, however often
  its cards were answered (identity `:one_of_run`): the first answer that makes it one counts, and a
  read one is never offered again.

  Read and written by whoever may change the suite's examples: its run may hold what the workflow's
  other readers do not look at. Every write a person makes has its `master_` twin. Changes are
  broadcast on `automation:eval_candidate:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.EvalCandidateAdmin]

  alias MishkaAutomation.Evals.Keep
  alias MishkaAutomation.Resources.Checks.{EvalReach, Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @people [:keep, :master_keep, :put_aside, :master_put_aside]
  @system [:offer, :checked]

  postgres do
    table "mishka_automation_eval_candidates"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :suite, on_delete: :delete
      reference :run, on_delete: :delete
      reference :card, on_delete: :delete
      reference :case, on_delete: :nilify
      reference :marked_by, on_delete: :nilify
    end

    custom_indexes do
      index [:suite_id, :state, :inserted_at], all_tenants?: true
      index [:run_id], all_tenants?: true
      index [:card_id], where: "card_id IS NOT NULL", all_tenants?: true
      index [:case_id], where: "case_id IS NOT NULL", all_tenants?: true
      index [:marked_by_id], where: "marked_by_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The runs of the person's own site that may become examples of an eval suite, and the ones that were read."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :waiting do
      description "The ended runs that wait to be read for one suite, the newest first: \"Wait for you\" on the Cases tab."
      argument :suite_id, :uuid, allow_nil?: false

      filter expr(
               suite_id == ^arg(:suite_id) and state == :waiting and
                 run.state in [:succeeded, :failed, :cancelled]
             )

      prepare build(
                sort: [inserted_at: :desc, id: :desc],
                load: [
                  run: [:number, :state, :input, :inserted_at],
                  card: [:answer, :answered_at]
                ]
              )

      pagination offset?: true, countable: true, default_limit: 12, required?: false
    end

    create :offer do
      description "Notes that a run may become an example, once for a run; a card's answer counts more than the run alone while it waits: its source's own."
      accept [:suite_id, :run_id, :card_id, :source, :why, :lesson, :check]
      upsert? true
      upsert_identity :one_of_run
      upsert_fields [:card_id, :source, :why, :lesson, :check]
      upsert_condition expr(state == :waiting and why == :run)
    end

    update :keep do
      description "Makes a run of the person's own site an example of its suite, as good or as not good with what was wrong, without its private details. `input` is what it starts with, as the person read and changed it."
      require_atomic? false
      accept [:problem, :reason]
      argument :mark, :atom, allow_nil?: false, constraints: [one_of: [:good, :not_good]]
      argument :input, :map
      argument :checks, {:array, :map}, default: []
      validate {TenantContext, require_master: false}
      change Keep
    end

    update :master_keep do
      description "Makes a run of any site an example of its suite: a master."
      require_atomic? false
      accept [:problem, :reason]
      argument :mark, :atom, allow_nil?: false, constraints: [one_of: [:good, :not_good]]
      argument :input, :map
      argument :checks, {:array, :map}, default: []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Keep
    end

    update :put_aside do
      description "Leaves a run of the person's own site out of the suite's examples: nobody can tell whether it is good, or it is skipped."
      require_atomic? false
      accept []

      argument :why, :atom,
        allow_nil?: false,
        constraints: [one_of: [:cannot_tell, :skipped]]

      validate {TenantContext, require_master: false}
      validate attribute_equals(:state, :waiting), message: "It was read already."
      change set_attribute(:state, arg(:why))
      change relate_actor(:marked_by)
      change set_attribute(:marked_at, &DateTime.utc_now/0)
    end

    update :master_put_aside do
      description "Leaves a run of any site out of its suite's examples: a master."
      require_atomic? false
      accept []

      argument :why, :atom,
        allow_nil?: false,
        constraints: [one_of: [:cannot_tell, :skipped]]

      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate attribute_equals(:state, :waiting), message: "It was read already."
      change TenantFromSite
      change set_attribute(:state, arg(:why))
      change relate_actor(:marked_by)
      change set_attribute(:marked_at, &DateTime.utc_now/0)
    end

    update :checked do
      description "Notes that a check was made, or refused, for the kind of problem it names: the suite's own."
      accept []
      change set_attribute(:checked, true)
    end
  end

  policies do
    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {EvalReach, of: :candidate, write: true}
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor, through: [:suite, :workflow]}
    end

    policy action(@people) do
      authorize_if {EvalReach, of: :candidate, write: true}
    end

    policy action(@people) do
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
    prefix "automation:eval_candidate"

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

    attribute :source, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
      description "The `MishkaAutomation.Evals.Source` that offered it, by its key."
    end

    attribute :why, :atom do
      allow_nil? false
      public? true
      default :run
      constraints one_of: [:run, :check, :rejected, :changes, :picked]

      description "How it came: from the workflow's runs, what a check found in one, a refused or returned card, or the random pick of the approved ones."
    end

    attribute :check, :string do
      public? true
      constraints max_length: 160
      description "The name of the check that found something, for one that came by it."
    end

    attribute :lesson, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether its reason was kept as a lesson too; such an example is never held back."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :waiting
      constraints one_of: [:waiting, :good, :not_good, :cannot_tell, :skipped]
    end

    attribute :problem, :string do
      public? true
      constraints min_length: 1, max_length: 120

      description "What was wrong with a not good one, in a few words; the runs with the same words are one kind of problem."
    end

    attribute :reason, :string do
      public? true
      constraints max_length: 2000
      description "What makes it a good answer, in the words of who read it."
    end

    attribute :checked, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether a check was made, or refused, for its kind of problem."
    end

    attribute :marked_at, :utc_datetime_usec, public?: true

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
    belongs_to :run, MishkaAutomation.Run, allow_nil?: false, public?: true

    belongs_to :card, MishkaAutomation.Wait do
      public? true
      description "The card whose answer made it; nil for a run a person asked to read."
    end

    belongs_to :case, MishkaAutomation.EvalCase do
      public? true
      description "The example made of it."
    end

    belongs_to :marked_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  identities do
    identity :one_of_run, [:suite_id, :run_id]
  end
end
