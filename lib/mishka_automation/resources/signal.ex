# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Signal do
  @moduledoc """
  One incoming event, stored as it reached a trigger (#15, #31): a schedule's time, a webhook call,
  a CMS event, a named signal, a test. It keeps where it came from (`source`: `schedule`,
  `webhook`, `cms`, `signal`, `manual`, `test`, or an extension's), the trigger type (`kind`), its
  id (`event_id`, by which a repeat is found), what happened (`outcome`, with a `note`), the
  trigger that looked at it and what it was called then (`trigger_title`), the workflow and the run it started, and what arrived (`payload`,
  shortened, with every value under a secret-like name hidden).

  | Outcome | The log says | Colour |
  |---|---|---|
  | `started` | started a run | green |
  | `repeated` | started nothing: a repeated id | grey |
  | `queued` | queued a run: it waits for a free slot (`max_parallel_runs`) | green |
  | `skipped` | skipped (the trigger or Automation is off, the workflow is not live, too many starts this minute, a check before the start said no) | amber |
  | `refused` | refused: the call was not signed right | rose |
  | `failed` | the run could not start | rose |

  Only the engine stores a signal: `:store` (`MishkaAutomation.Resources.Actions.Fire`) and
  `:refused` (a webhook call refused for its signature), which pass their policy in AshOban's
  private context only and keep what arrived cut down
  (`MishkaAutomation.Resources.Changes.StoreSignal`). The Settings page's Triggers part reads
  them: its settings area, or all of Automation, opens them, a site user only its own site's.

  Every signal is broadcast on `automation:signal:<site_id>:created` (`MishkaAutomation.Topics.signals/1`).
  They are kept for the site's days (`MishkaAutomation.Triggers.Defaults`, `signal_days`) and
  trimmed every night (`MishkaAutomation.Resources.Fragments.SignalTrim`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.SignalTrim]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @outcomes [:started, :queued, :repeated, :skipped, :refused, :failed]

  @doc "Every outcome a signal may have."
  @spec outcomes() :: [atom()]
  def outcomes, do: @outcomes

  postgres do
    table "mishka_automation_signals"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :trigger, on_delete: :nilify
      reference :workflow, on_delete: :nilify
      reference :run, on_delete: :nilify
    end

    custom_indexes do
      index [:trigger_id], where: "trigger_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:site_id, :inserted_at]
      index [:trigger_id, :event_id]
      index [:run_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :store do
      description "The engine stores one incoming event and what it did."

      accept [
        :source,
        :kind,
        :event_id,
        :outcome,
        :note,
        :payload,
        :sandbox,
        :trigger_id,
        :trigger_title,
        :workflow_id,
        :run_id
      ]

      change MishkaAutomation.Resources.Changes.StoreSignal
    end

    create :refused do
      description "The engine stores a webhook call refused for its signature, before any run."

      accept [
        :source,
        :kind,
        :event_id,
        :note,
        :payload,
        :trigger_id,
        :trigger_title,
        :workflow_id
      ]

      change set_attribute(:outcome, :refused)
      change MishkaAutomation.Resources.Changes.StoreSignal
    end

    read :log do
      description "A site's signals, newest first: all, those that started (or queued) a run, or those that started nothing; of one kind when given."
      argument :shown, :atom, default: :all, constraints: [one_of: [:all, :started, :nothing]]
      argument :kind, :string

      filter expr(
               (^arg(:shown) == :all or
                  (^arg(:shown) == :started and outcome in [:started, :queued]) or
                  (^arg(:shown) == :nothing and outcome not in [:started, :queued])) and
                 (is_nil(^arg(:kind)) or kind == ^arg(:kind))
             )

      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination keyset?: true, default_limit: 30, required?: false
    end

    read :master_log do
      description "Every site's signals, newest first, as log reads one site's: a master on All sites."
      multitenancy :bypass
      argument :shown, :atom, default: :all, constraints: [one_of: [:all, :started, :nothing]]
      argument :kind, :string

      filter expr(
               (^arg(:shown) == :all or
                  (^arg(:shown) == :started and outcome in [:started, :queued]) or
                  (^arg(:shown) == :nothing and outcome not in [:started, :queued])) and
                 (is_nil(^arg(:kind)) or kind == ^arg(:kind))
             )

      prepare build(sort: [id: :desc])
      pagination keyset?: true, default_limit: 30, required?: false
      validate {TenantContext, require_master: true}
    end
  end

  policies do
    bypass [action([:store, :refused]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:store, :refused]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions,
                    permissions: [
                      "admin:dashboard:automation:settings",
                      "admin:api:automation:settings"
                    ]}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:signal"

    publish_all :create, [[nil, :site_id], "created"]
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
      constraints max_length: 40
    end

    attribute :kind, :string do
      allow_nil? false
      public? true
      constraints max_length: 80
    end

    attribute :event_id, :string, public?: true, constraints: [max_length: 200]

    attribute :outcome, :atom do
      allow_nil? false
      public? true
      constraints one_of: @outcomes
    end

    attribute :note, :string, public?: true, constraints: [max_length: 500]

    attribute :trigger_title, :string do
      public? true
      constraints max_length: 200
      description "What the trigger was called when the event arrived; it may be edited since."
    end

    attribute :payload, :map, allow_nil?: false, default: %{}, public?: true
    attribute :sandbox, :boolean, allow_nil?: false, default: false, public?: true

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :trigger, MishkaAutomation.Trigger, public?: true
    belongs_to :workflow, MishkaAutomation.Workflow, public?: true

    belongs_to :run, MishkaAutomation.Run do
      public? true
      read_action :read_any
    end
  end
end
