# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipt do
  @moduledoc """
  One agent receipt of a site, saved after the CMS core forgot it (#81). The core keeps a receipt
  one hour, in memory, on one node (`MishkaCmsCore.Agent.Receipts`); this row keeps what the core
  announced on `"agent:receipt:finished"` (`MishkaCmsCore.Agent.Receipt.to_public/1`), so a page,
  a tool or a person reads it later and from any node.

  It holds exactly what the public receipt holds, and nothing the core did not give: the ids
  (`receipt_id`, the core's `rcpt_…`; `subject_id`; `actor_id`), names and statuses, the stages
  with their evidence (string keys and scalar values, as the core redacted them), the redacted
  `error`, the operation's `required` stage names and its `visibility` permission names. Never
  content, params, the record or a changeset. Of the core's `meta` only the run a change came from is
  kept (`origin`), and it is shown to nobody. The `status` is the core's, copied, or the core's own
  rule on the merged stages.

  `evidence_at` is the newest `at` of the stages (the receipt's `finished_at` when no stage has
  one): a late stage (`:job_done`, `:ui_observed`) is checked after the operation ended, so a
  newer copy of a receipt always has a later one.

  ## Writing

  Only the writer saves (`MishkaAutomation.Receipts.Writer`, `:save` in AshOban's private
  context, as the engine's other writes): no person updates or deletes a receipt. A save is an
  upsert by `receipt_id`, kept only when its `evidence_at` is not older than the row's, so a
  receipt that arrives twice never doubles, and an older copy that arrives last changes nothing.
  Late evidence, of this node or of another, is merged in (`MishkaAutomation.Receipts.Merge`): a
  stage only moves forward, and one another node saw keeps that node's name.

  ## Reading

  `:read` and `:recent` read one site's receipts, `:master_recent` every site's (a master on All
  sites), and `:get_by_receipt_id` one receipt by the core's id, on any site the reader reaches.
  Every read keeps only what the reader may read, by the core's three tests
  (`MishkaAutomation.Resources.Checks.ReceiptReader`): a receipt that fails one is "not found",
  the same as an id that does not exist.

  ## Keeping

  Every night `:purge` counts each site's receipts by the hour (`MishkaAutomation.ReceiptCount`),
  so the numbers outlive the rows; removes the evidence of those older than
  `MishkaAutomation.Settings.SiteLimits.receipt_evidence_days/1` (`thinned_at`; their summary and the
  stage that stopped them stay); then removes the receipts older than
  `MishkaAutomation.Settings.SiteLimits.receipt_days/1` and those over `cap/0`, a slice of 1,000
  rows at a time (`MishkaAutomation.Resources.Actions.PurgeReceipts`).

  ## Real time

  Each saved receipt is broadcast on `automation:<site_id>:events`
  (`MishkaAutomation.Topics.events/1`), the Control room's events topic (#76), with the receipt
  as the notification's data.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [GuardedStruct.AshResource, AshOban],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Checks.ReceiptReader
  alias MishkaAutomation.Run.Log
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @statuses [:verified, :failed, :partial, :unverified]
  @sources [:admin, :api, :agent, :job, :system, :test]
  @actor_kinds [:master, :user, :system]
  @cap 50_000
  @saved [
    :receipt_id,
    :operation,
    :resource,
    :action,
    :subject_id,
    :actor_id,
    :actor_kind,
    :source,
    :status,
    :required,
    :visibility,
    :stages,
    :started_at,
    :finished_at,
    :elapsed_us,
    :evidence_at,
    :node,
    :origin,
    :error
  ]

  @doc "The attributes a receipt is saved with, all of them the writer's."
  @spec saved_fields() :: [atom()]
  def saved_fields, do: @saved

  @doc "The statuses a receipt has, as the core names them."
  @spec statuses() :: [atom()]
  def statuses, do: @statuses

  @doc "Who asked for an operation, as the core names it."
  @spec sources() :: [atom()]
  def sources, do: @sources

  @doc "The most receipts one site keeps; the nightly purge removes the oldest over it."
  @spec cap() :: pos_integer()
  def cap, do: Application.get_env(:mishka_automation, __MODULE__, [])[:cap] || @cap

  postgres do
    table "mishka_automation_receipts"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end

    custom_indexes do
      index [:finished_at]
      index [:operation, :finished_at]
      index [:status, :finished_at]
      index [:subject_id]
    end
  end

  guardedstruct do
    auto_wire true

    field :operation, String.t(),
      derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

    sub_field :stages, list(struct()), structs: true do
      field :kind, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=60)"
      field :name, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=120)"
      field :key, String.t(), derives: "validate(optional=[string, max_len=200])"
      field :layer, String.t(), derives: "validate(string, not_empty, max_len=20)"

      field :status, String.t(),
        enforce: true,
        derives: "validate(enum=String[verified::failed::skipped::unverified])"

      field :reason, String.t(), derives: "validate(optional=[string, max_len=60])"
      field :limits, String.t(), derives: "validate(optional=[string, max_len=200])"
      field :at, String.t(), derives: "validate(optional=[string, max_len=40])"
      field :elapsed_us, integer(), derives: "validate(optional=[integer])"
      field :node, String.t(), derives: "validate(optional=[string, max_len=200])"
      dynamic_field :expected, doc: "What was claimed, as the core redacted it."
      dynamic_field :observed, doc: "What the stage's own check found, as the core redacted it."
    end
  end

  oban do
    scheduled_actions do
      schedule :purge, "37 3 * * *" do
        action :purge
        queue(:automation)
        priority 3
        list_tenants(MishkaAutomation.Resources.Actions.TrimJournal)
        worker_module_name(MishkaAutomation.Engine.Workers.PurgeReceipts)
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "The writer keeps one receipt the core announced, or a newer copy of it."

      accept @saved

      upsert? true
      upsert_identity :one_per_receipt

      upsert_fields List.delete(@saved, :receipt_id) ++ [:updated_at]

      upsert_condition expr(evidence_at <= upsert_conflict(:evidence_at))
    end

    read :get_by_receipt_id do
      description "One receipt by the core's id, on any site the reader reaches."
      get? true
      multitenancy :bypass
      argument :receipt_id, :string, allow_nil?: false, constraints: [max_length: 64]
      filter expr(receipt_id == ^arg(:receipt_id))
    end

    read :by_receipt_ids do
      description "The saved copies late evidence is merged into, in the order of their ids: the writer's."
      multitenancy :bypass
      argument :receipt_ids, {:array, :string}, allow_nil?: false
      filter expr(receipt_id in ^arg(:receipt_ids))
      prepare build(sort: [receipt_id: :asc])
    end

    read :recent do
      description "The site's receipts, newest first, narrowed by what the arguments name."
      argument :operation, :string
      argument :status, :atom, constraints: [one_of: @statuses]
      argument :source, :atom, constraints: [one_of: @sources]
      argument :actor_kind, :atom, constraints: [one_of: @actor_kinds]
      argument :subject_id, :string
      argument :from, :utc_datetime_usec
      argument :to, :utc_datetime_usec
      argument :limit, :integer, default: 20, constraints: [min: 1, max: 100]
      prepare MishkaAutomation.Resources.Preparations.RecentReceipts
    end

    read :master_recent do
      description "Every site's receipts, newest first, narrowed by what the arguments name: a master on All sites."
      multitenancy :bypass
      argument :operation, :string
      argument :status, :atom, constraints: [one_of: @statuses]
      argument :source, :atom, constraints: [one_of: @sources]
      argument :actor_kind, :atom, constraints: [one_of: @actor_kinds]
      argument :subject_id, :string
      argument :from, :utc_datetime_usec
      argument :to, :utc_datetime_usec
      argument :limit, :integer, default: 20, constraints: [min: 1, max: 100]
      validate {TenantContext, require_master: true}
      prepare MishkaAutomation.Resources.Preparations.RecentReceipts
    end

    read :log do
      description "One site's receipts as lines of the Control room's log, newest first."
      argument :since, :utc_datetime_usec
      argument :until, :utc_datetime_usec
      argument :level, :string
      argument :levels, {:array, :atom}, constraints: [items: [one_of: Log.levels()]]
      argument :source, :string
      argument :q, :string
      argument :by, :string
      argument :run_id, :uuid
      argument :workflow_id, :uuid
      argument :project_id, :uuid
      argument :started_by, :string
      argument :site_id, :uuid
      argument :receipt_id, :string
      argument :op, :string
      argument :rstatus, :string
      argument :rsource, :string
      argument :rnode, :string
      prepare MishkaAutomation.Resources.Preparations.ReceiptLog
      pagination keyset?: true, required?: false, default_limit: 40
    end

    read :master_log do
      description "Every site's receipts as lines of the Control room's log: a master on All sites."
      multitenancy :bypass
      argument :since, :utc_datetime_usec
      argument :until, :utc_datetime_usec
      argument :level, :string
      argument :levels, {:array, :atom}, constraints: [items: [one_of: Log.levels()]]
      argument :source, :string
      argument :q, :string
      argument :by, :string
      argument :run_id, :uuid
      argument :workflow_id, :uuid
      argument :project_id, :uuid
      argument :started_by, :string
      argument :site_id, :uuid
      argument :receipt_id, :string
      argument :op, :string
      argument :rstatus, :string
      argument :rsource, :string
      argument :rnode, :string
      validate {TenantContext, require_master: true}
      prepare MishkaAutomation.Resources.Preparations.ReceiptLog
      pagination keyset?: true, required?: false, default_limit: 40
    end

    action :purge, :integer do
      description "Counts the site's receipts by the hour, removes old evidence, then the receipts older than its days and those over the cap, 1,000 at a time; answers how many went."
      transaction? false
      run MishkaAutomation.Resources.Actions.PurgeReceipts
    end

    destroy :purged do
      description "One slice of receipts the purge removes."
    end
  end

  policies do
    bypass [action([:save, :purge, :purged]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:save, :purge, :purged]) do
      forbid_if always()
    end

    policy action_type(:read) do
      access_type :filter
      authorize_if ReceiptReader
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    publish :save, [:site_id, "events"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_primary_key :id

    attribute :receipt_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 64, match: ~r/^rcpt_[a-z0-9]+$/
      description "The core's correlation id of the receipt."
    end

    attribute :operation, :string, allow_nil?: false, public?: true
    attribute :resource, :string, public?: true, constraints: [max_length: 200]
    attribute :action, :string, public?: true, constraints: [max_length: 120]
    attribute :subject_id, :string, public?: true, constraints: [max_length: 120]
    attribute :actor_id, :string, public?: true, constraints: [max_length: 120]

    attribute :actor_kind, :atom,
      allow_nil?: false,
      default: :system,
      public?: true,
      constraints: [one_of: @actor_kinds]

    attribute :source, :atom,
      allow_nil?: false,
      default: :system,
      public?: true,
      constraints: [one_of: @sources]

    attribute :status, :atom, allow_nil?: false, public?: true, constraints: [one_of: @statuses]

    attribute :required, {:array, :string} do
      allow_nil? false
      default []
      public? true
      description "The stage names the operation declared as what \"it worked\" means."
    end

    attribute :visibility, {:array, :string} do
      allow_nil? false
      default []
      public? true

      description "The permission names whose holders may read the receipt (the operation's areas)."
    end

    attribute :stages, {:array, :map}, allow_nil?: false, default: [], public?: true
    attribute :started_at, :utc_datetime_usec, public?: true
    attribute :finished_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :elapsed_us, :integer, public?: true, constraints: [min: 0]

    attribute :evidence_at, :utc_datetime_usec do
      allow_nil? false
      public? true
      description "The newest `at` of the stages: a newer copy of the receipt has a later one."
    end

    attribute :node, :string, public?: true, constraints: [max_length: 200]
    attribute :error, :map, public?: true

    attribute :origin, :map do
      description "The run whose change it is of, for the loop guard of what it starts; nil for none."
    end

    attribute :thinned_at, :utc_datetime_usec do
      public? true
      description "When its evidence was removed; nil while it is whole."
    end

    create_timestamp :saved_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end
  end

  identities do
    identity :one_per_receipt, [:receipt_id], all_tenants?: true
  end
end
