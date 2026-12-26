# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelDelivery do
  @moduledoc """
  One message the site sends to a room of a chat (`MishkaAutomation.Channels.Message`, #48), from the
  moment it is asked for to how it ended. `MishkaAutomation.Channels.deliver/4` writes it, and
  `MishkaAutomation.Channels.Outbox` sends it.

  | `state` | What it means |
  |---|---|
  | `:queued` | it waits: for the ones before it in its room, for `send_after`, or for its account or its room to go on |
  | `:sending` | the platform is being asked now |
  | `:sent` | the platform took all of it |
  | `:failed` | the platform refused it, or was down for a day; `note` says which |
  | `:uncertain` | it was sent and no answer came: it may have arrived, so it is never sent again by itself |

  The messages of one room go one after the other, in the order they were asked for: only its first
  unfinished one may be sent (`first?`). `key` names the message for its sender, once in a room.

  `message` is what was asked for, without its short-lived `handle`, which is sealed and gone once
  the message ended. `message_ids` are the platform's ids of the parts it took, so a message that
  is tried again goes on where it stopped. `note` is a sentence with nothing of the message in it.

  `:again` is a person's: it puts a message that was not delivered in its room's queue once more. The
  other writes are the outbox's. Every write publishes `"delivery"` on
  `MishkaAutomation.Topics.bots/1`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Changes.{ChannelDeliveryAgain, ChannelDeliverySend}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.{SiteFromTenant, TenantFromSite}
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:channels:write", "admin:api:automation:channels:write"]
  @readers ["admin:dashboard:automation:channels", "admin:api:automation:channels"] ++ @writers
  @engine [:engine_read, :put, :send, :claim, :part, :ended, :go_on, :lost, :trimmed]
  @states [:queued, :sending, :sent, :failed, :uncertain]

  postgres do
    table "mishka_automation_channel_deliveries"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :account, on_delete: :delete
      reference :room, on_delete: :delete
      reference :edits, on_delete: :delete
    end

    custom_indexes do
      index [:account_id, :inserted_at], all_tenants?: true
      index [:edits_id], where: "edits_id IS NOT NULL", all_tenants?: true

      index [:room_id, :inserted_at],
        where: "state IN ('queued', 'sending')",
        name: "mishka_automation_channel_deliveries_open",
        all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :send do
        action :send
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                state == :queued and (is_nil(send_after) or send_after <= now()) and
                  account.state == :connected and is_nil(room.paused_at) and first?
              )

        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(1)
        on_error :lost

        # Asked again, a job that waits for a time comes at once: its row says whether it may.
        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :retryable],
            keys: [:primary_key]
          ],
          replace: [scheduled: [:scheduled_at]]
        )

        worker_module_name(MishkaAutomation.Channels.Workers.Send)
        scheduler_module_name(MishkaAutomation.Channels.Schedulers.Send)
      end

      trigger :lost do
        action :lost
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :sending and updated_at < ago(5, :minute))
        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Channels.Workers.Lost)
        scheduler_module_name(MishkaAutomation.Channels.Schedulers.Lost)
      end
    end
  end

  actions do
    read :read do
      description "What the site sent to its chats, and how each ended."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "What every site sent to its chats: a master on All sites."
      multitenancy :bypass
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination offset?: true, keyset?: true, countable: true, required?: false
      validate {TenantContext, require_master: true}
    end

    read :engine_read do
      description "The outbox's read: every site's messages when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :put do
      description "The outbox: a message in its room's queue, once for one key."
      accept [:account_id, :room_id, :key, :message, :sealed_handle, :edits_id]
      upsert? true
      upsert_identity :once
      upsert_fields []
      change SiteFromTenant
    end

    update :send do
      description "The job: sends the message, when it is the first of its room."
      require_atomic? false
      transaction? false
      accept []
      change ChannelDeliverySend
    end

    update :claim do
      description "The outbox: the platform is asked from now on."
      accept []
      change filter(expr(state == :queued and first?))
      change set_attribute(:state, :sending)
    end

    update :part do
      description "The outbox: the platform took one part, and more follow."
      accept [:message_ids]
    end

    update :ended do
      description "The outbox: how asking the platform ended."
      accept [:state, :message_ids, :note, :send_after, :down_since, :tries]
      change set_attribute(:sent_at, &DateTime.utc_now/0), where: attribute_equals(:state, :sent)

      change set_attribute(:sealed_handle, nil),
        where: attribute_in(:state, [:sent, :failed, :uncertain])
    end

    update :go_on do
      description "The outbox: its account goes on, so it waits for no time any more."
      accept []
      change filter(expr(state == :queued))
      change set_attribute(:send_after, nil)
    end

    update :lost do
      description "The job: the server stopped while the platform was asked, so nobody knows how it ended."
      require_atomic? false
      accept []
      change filter(expr(state == :sending))
      change set_attribute(:state, :uncertain)
      change set_attribute(:sealed_handle, nil)
      change set_attribute(:note, "The server stopped while it was sent, so it may have arrived.")
    end

    update :again do
      description "Sends a message that was not delivered once more, in its room's turn."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change ChannelDeliveryAgain
    end

    update :master_again do
      description "Sends a message of any site that was not delivered once more: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change ChannelDeliveryAgain
    end

    destroy :trimmed do
      description "One message the nightly trim deletes."
    end
  end

  policies do
    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@engine) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:update) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [[nil, :site_id], "bots"], event: "delivery"
    publish_all :update, [[nil, :site_id], "bots"], event: "delivery"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :key, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "Its sender's own name of it, such as a step run's id: once in a room."
    end

    attribute :message, :map do
      allow_nil? false
      public? true
      sensitive? true
      description "What was asked for (`MishkaAutomation.Channels.Message`), without its handle."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :queued
      constraints one_of: @states
    end

    attribute :message_ids, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The platform's ids of the parts it took, in order."
    end

    attribute :tries, :integer do
      allow_nil? false
      public? true
      default 0
      description "How often the platform was asked in vain."
    end

    attribute :note, :string, public?: true, constraints: [max_length: 500]

    attribute :send_after, :utc_datetime_usec do
      public? true
      description "Not before this, because the platform named a time or was down."
    end

    attribute :down_since, :utc_datetime_usec do
      public? true
      description "When the platform was first down for it; nil once it answered."
    end

    attribute :sent_at, :utc_datetime_usec, public?: true

    attribute :sealed_handle, :string do
      sensitive? true
      description "The platform's short-lived way to answer one event, sealed; nil once it ended."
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

    belongs_to :account, MishkaAutomation.ChannelAccount, allow_nil?: false, public?: true
    belongs_to :room, MishkaAutomation.ChannelRoom, allow_nil?: false, public?: true

    belongs_to :edits, MishkaAutomation.ChannelDelivery do
      public? true
      description "The message it is another text for; nil for a message of its own."
    end
  end

  calculations do
    calculate :first?,
              :boolean,
              expr(
                not exists(
                  room.deliveries,
                  state in [:queued, :sending] and
                    (inserted_at < parent(inserted_at) or
                       (inserted_at == parent(inserted_at) and id < parent(id)))
                )
              ) do
      description "Whether no message of its room before it is unfinished."
    end
  end

  identities do
    identity :once, [:room_id, :key]
  end

  @doc "The permissions that let a person send a message again."
  @spec writers() :: [String.t()]
  def writers, do: @writers

  @doc "The states of a message, in the order a page lists them."
  @spec states() :: [atom()]
  def states, do: @states
end
