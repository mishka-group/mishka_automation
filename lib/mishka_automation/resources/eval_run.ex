# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalRun do
  @moduledoc """
  One run of a `MishkaAutomation.EvalSuite` (#69): why it ran, who asked, who it read as, the
  model (for Knowledge, the embedding model of the space it searched, or words alone), its result
  and its time; each case's own is a `MishkaAutomation.EvalResult`.

  For Knowledge (#242) a run keeps, for the suite and in `memories` for each memory its cases
  ask: the cases, the ones that pass, the ones that got worse (passed in the run before and do
  not now), recall at 3 and at 10, and the mean reciprocal rank. A hybrid run keeps the same
  numbers of the words arm alone in `words`, so the page compares them; a run on a site that
  picked a reranker names it in `reranker` and keeps the numbers of the same search without it
  in `unranked` (#243). `passed` says whether it
  reached the suite's bar, `bar` the bar it was measured against.

  Its life: `:running` while its cases run, then `:done`, or `:failed` with `failure` when it
  could not run (no reader, a reader who may not read Knowledge, an error). Written only by the
  suite's run (`MishkaAutomation.Knowledge.Eval`); whoever reads the suite reads its runs.
  Changes are broadcast on `automation:eval_run:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.EvalRunAdmin]

  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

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
  @numbers [:cases, :passing, :worse, :recall_3, :recall_10, :mrr]

  postgres do
    table "mishka_automation_eval_runs"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :suite, on_delete: :delete
      reference :by, on_delete: :nilify
      reference :reader, on_delete: :nilify
    end

    custom_indexes do
      index [:suite_id, :finished_at], all_tenants?: true
      index [:inserted_at]
      index [:space_id], where: "space_id IS NOT NULL", all_tenants?: true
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

    read :of_suite do
      description "The runs of one suite, newest first, a page at a time: the Runs tab."
      argument :suite_id, :uuid, allow_nil?: false
      filter expr(suite_id == ^arg(:suite_id))
      prepare build(sort: [inserted_at: :desc], load: [:by])
      pagination offset?: true, countable: true, default_limit: 12, required?: false
    end

    create :begin do
      description "Starts a run of a suite: the suite's run's own."
      accept [:suite_id, :why, :by_id, :reader_id, :mode, :space_id, :model, :reranker, :bar]
      change set_attribute(:state, :running)
      change set_attribute(:started_at, &DateTime.utc_now/0)
    end

    update :finish do
      description "Keeps a run's numbers once its cases ran: the suite's run's own."
      accept @numbers ++ [:words, :unranked, :memories, :passed, :ms]
      change set_attribute(:state, :done)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :fail do
      description "Keeps why a run could not run: the suite's run's own."
      accept [:failure, :ms]
      change set_attribute(:state, :failed)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end
  end

  policies do
    policy action([:begin, :finish, :fail]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:eval_run"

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

    attribute :why, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:hand, :notes, :space, :model, :settings, :night]

      description "What started it: a person, notes gained, a space before it goes live, a new model, new search settings, the night."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :running
      constraints one_of: [:running, :done, :failed]
    end

    attribute :mode, :atom do
      allow_nil? false
      public? true
      default :words
      constraints one_of: [:words, :hybrid]
      description "How Knowledge searched: by words alone, or by words and meaning."
    end

    attribute :space_id, :uuid do
      public? true
      description "The embedding space its meaning arm read."
    end

    attribute :model, :string do
      public? true
      constraints max_length: 200

      description "The model it ran on: for Knowledge, the space's embedding model, nil for words alone."
    end

    attribute :bar, :integer, allow_nil?: false, public?: true, default: 90
    attribute :cases, :integer, allow_nil?: false, public?: true, default: 0
    attribute :passing, :integer, allow_nil?: false, public?: true, default: 0
    attribute :worse, :integer, allow_nil?: false, public?: true, default: 0
    attribute :recall_3, :float, public?: true
    attribute :recall_10, :float, public?: true
    attribute :mrr, :float, public?: true

    attribute :passed, :boolean do
      public? true
      description "Whether it reached the bar."
    end

    attribute :words, :map do
      public? true

      description "A hybrid run's numbers of the words arm alone: `cases`, `passing`, `recall_3`, `recall_10`, `mrr`."
    end

    attribute :reranker, :string do
      public? true
      constraints max_length: 200

      description "The reranker and model that ordered its hits (`req_llm cohere:rerank-v3.5`), nil when none was on."
    end

    attribute :unranked, :map do
      public? true

      description "A run with a reranker: the numbers of the same search without it, `cases`, `passing`, `recall_3`, `recall_10`, `mrr`."
    end

    attribute :memories, :map do
      allow_nil? false
      public? true
      default %{}

      description "The numbers of each memory its cases asked, by the memory's id (`\"all\"` for cases that name none)."
    end

    attribute :failure, :string do
      public? true
      constraints max_length: 500
    end

    attribute :ms, :integer, public?: true

    attribute :cost, :decimal do
      public? true

      description "What its calls to a model cost; nil while it is not counted (Knowledge's words cost nothing)."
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

    belongs_to :suite, MishkaAutomation.EvalSuite, allow_nil?: false, public?: true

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

    has_many :results, MishkaAutomation.EvalResult do
      public? true
      destination_attribute :run_id
    end
  end
end
