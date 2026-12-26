# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelEvent do
  @moduledoc """
  One thing a chat told the site (`MishkaAutomation.Channels.Heard`), kept once (#48): the row is
  written before the platform is answered, and what it starts is a job over the row.

  The platform's own id of the event is unique for one account, so the same event told again adds
  one to `repeats` and starts nothing.

  | `state` | What it means |
  |---|---|
  | `:waiting` | kept, and not told yet; while its account or its room is paused it stays so |
  | `:told` | told to whoever waits for a chat: `taken_by` says who took it, nil when nobody did |
  | `:kept` | told to nobody, because its account was being connected or had ended |
  | `:refused` | a request that was not the platform's: a line with when and why, and nothing of what it said |

  `text` is what a person wrote, untrusted. `sealed_handle` is the platform's short-lived way to
  answer this one event, sealed, and gone as soon as the event was told. `note` is a sentence for
  the log of the channel, with nothing of the chat in it.

  Every action that writes is the door's or its job's (`MishkaAutomation.Channels.Door`,
  `MishkaAutomation.Channels.Inbox`). Every write publishes `"event"` on
  `MishkaAutomation.Topics.bots/1`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.ChannelEventTrim]

  alias MishkaAutomation.Resources.Changes.ChannelEventTell
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @readers [
    "admin:dashboard:automation:channels",
    "admin:api:automation:channels",
    "admin:dashboard:automation:channels:write",
    "admin:api:automation:channels:write"
  ]
  @engine [:engine_read, :keep, :refuse, :tell, :told, :give_up, :forget]
  @kinds MishkaAutomation.Channels.Heard.kinds()

  @said [
    :account_id,
    :event_id,
    :kind,
    :room_external_id,
    :room_name,
    :room_kind,
    :thread,
    :from_external_id,
    :from_name,
    :from_bot?,
    :from_roles,
    :text,
    :alone?,
    :command,
    :press_action,
    :press_message_id,
    :message_id,
    :reply_to,
    :at,
    :sealed_handle
  ]

  postgres do
    table "mishka_automation_channel_events"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :account, on_delete: :delete
      reference :room, on_delete: :nilify
    end

    custom_indexes do
      index [:account_id, :inserted_at], all_tenants?: true
      index [:room_id, :inserted_at], where: "room_id IS NOT NULL", all_tenants?: true
      index [:inserted_at], where: "state = 'waiting'", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :tell do
        action :tell
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                state == :waiting and account.state != :paused and
                  not exists(
                    account.rooms,
                    external_id == parent(room_external_id) and not is_nil(paused_at)
                  )
              )

        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :give_up

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Channels.Workers.Tell)
        scheduler_module_name(MishkaAutomation.Channels.Schedulers.Tell)
      end
    end
  end

  actions do
    read :read do
      description "What the site's chats told it."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "What the chats of every site told: a master on All sites."
      multitenancy :bypass
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination offset?: true, keyset?: true, countable: true, required?: false
      validate {TenantContext, require_master: true}
    end

    read :engine_read do
      description "The job's read: every site's events when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :keep do
      description "The door: keeps one event, once; the same event again is counted."
      accept @said
      upsert? true
      upsert_identity :once
      upsert_fields [:repeats]
      change SiteFromTenant
      change atomic_update(:repeats, expr(repeats + 1))
    end

    create :refuse do
      description "The door: a line of a request that was not the platform's, with nothing of what it said."
      accept [:account_id, :note]
      change SiteFromTenant
      change set_attribute(:event_id, &Ash.UUIDv7.generate/0)
      change set_attribute(:state, :refused)
      change set_attribute(:at, &DateTime.utc_now/0)
    end

    update :tell do
      description "The job: finds its room and tells it to whoever waits for a chat."
      require_atomic? false
      transaction? false
      accept []
      change ChannelEventTell
    end

    update :told do
      description "The job: how telling it ended, and the names that were found for it."

      accept [
        :state,
        :taken_by,
        :note,
        :room_id,
        :text,
        :room_name,
        :from_name,
        :from_external_id
      ]

      change set_attribute(:sealed_handle, nil)
    end

    update :give_up do
      description "The job: telling it failed three times."
      accept []
      change set_attribute(:state, :told)
      change set_attribute(:sealed_handle, nil)
      change set_attribute(:note, "Reading it stopped with an error three times.")
    end

    update :forget do
      description "Whoever wrote it asked to be forgotten: only that something was heard stays, so the same event is still known (`MishkaAutomation.Bots.Forget`)."
      accept []
      change set_attribute(:text, nil)
      change set_attribute(:command, nil)
      change set_attribute(:from_name, nil)
      change set_attribute(:from_external_id, nil)
      change set_attribute(:from_roles, [])
      change set_attribute(:sealed_handle, nil)

      change atomic_update(
               :room_name,
               expr(if room_kind == :direct, do: nil, else: room_name)
             )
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

    # Of a person's actions alone, which only read: one that held for every action would refuse the
    # nightly trim, whose bypass stands in its fragment, behind it.
    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [:site_id, "bots"], event: "event"
    publish_all :update, [:site_id, "bots"], event: "event"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :event_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "The platform's own id of it, unique for its account."
    end

    attribute :kind, :atom do
      public? true
      constraints one_of: @kinds
      description "What happened (`MishkaAutomation.Channels.Heard`); nil for a refused request."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :waiting
      constraints one_of: [:waiting, :told, :kept, :refused]
    end

    attribute :repeats, :integer do
      allow_nil? false
      public? true
      default 0
      description "How many more times the platform told the same event."
    end

    attribute :room_external_id, :string, public?: true, constraints: [max_length: 200]
    attribute :room_name, :string, public?: true, constraints: [max_length: 200]

    attribute :room_kind, :atom,
      public?: true,
      constraints: [one_of: [:direct, :group, :channel]]

    attribute :thread, :string, public?: true, constraints: [max_length: 200]
    attribute :from_external_id, :string, public?: true, constraints: [max_length: 200]
    attribute :from_name, :string, public?: true, constraints: [max_length: 200]
    attribute :from_bot?, :boolean, allow_nil?: false, public?: true, default: false

    attribute :from_roles, {:array, :string} do
      allow_nil? false
      default []
      constraints items: [max_length: 200]

      description "The platform's ids of the roles they had there when they wrote (`MishkaAutomation.Channels.Rules`, `role`)."
    end

    attribute :text, :string do
      public? true
      sensitive? true
      constraints max_length: 20_000, trim?: false, allow_empty?: true
      description "What the person wrote: untrusted, and kept as long as its account keeps texts."
    end

    attribute :alone?, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether nobody but the bot was shown its text, though the room has others."
    end

    attribute :command, :string, public?: true, constraints: [max_length: 64]
    attribute :press_action, :string, public?: true, constraints: [max_length: 64]
    attribute :press_message_id, :string, public?: true, constraints: [max_length: 200]
    attribute :message_id, :string, public?: true, constraints: [max_length: 200]
    attribute :reply_to, :string, public?: true, constraints: [max_length: 200]

    attribute :at, :utc_datetime_usec do
      allow_nil? false
      public? true
      description "When it happened, as the platform says it."
    end

    attribute :sealed_handle, :string do
      sensitive? true
      description "The platform's short-lived way to answer it, sealed; nil once it was told."
    end

    attribute :taken_by, :string do
      public? true
      constraints max_length: 120
      description "Who took it (`t:MishkaAutomation.Channels.outcome/0`)."
    end

    attribute :note, :string, public?: true, constraints: [max_length: 500]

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
    belongs_to :room, MishkaAutomation.ChannelRoom, public?: true
  end

  identities do
    identity :once, [:account_id, :event_id]
  end
end
