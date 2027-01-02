# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BotItem do
  @moduledoc """
  One item of a bot's mailbox (#59): what a person asked it, and what became of it.

  ## Its states

    * `waiting`: nobody took it yet. With `wake` it begins by itself (`:begin`), without it when
      something else wakes the bot. It also waits while the bot is paused, and until `not_before`
      when the bot has used its wakes of the day;
    * `taken`: the bot woke for it: `run_id` is that wake, `taken_at` when;
    * `answered`: with its `answer`, the `sources` it answered from
      (`MishkaAutomation.Bots.Sources`), and its `cost`;
    * `failed`: `note` says why.

  `MishkaAutomation.Bots.Wakes` moves it. A run that ends ends its item (`:end_wake`, on `:run_ended`).

  ## Who may do what

  Reading takes the bots area on the person's own site, and then their own items, or all of them for
  whoever may read the site's Knowledge, since an answer holds what the notes say. Writing one takes the
  write area and the right to use every tool of the bot
  (`MishkaAutomation.Resources.Validations.MayAskBot`): nobody reaches through a bot what they may not reach
  themselves.

  ## How long it is kept

  An item that ended is deleted as many days later as the records of a workflow's runs are kept by
  default (`:sweep`), and at once with the account of the person who wrote it.

  ## Real time

  Each write is told on the site's bots topic (`MishkaAutomation.Topics.bots/1`) as `item`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [GuardedStruct.AshResource, AshOban],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.BotItemAdmin]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Actions.{BeginWake, EndWake}
  alias MishkaAutomation.Resources.Changes.BotItemWakes
  alias MishkaAutomation.Resources.Validations.MayAskBot
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]
  @readers ["admin:dashboard:automation:bots", "admin:api:automation:bots"] ++ @writers
  @knowledge ["admin:dashboard:automation:knowledge", "admin:api:automation:knowledge"]
  @said [:bot_id, :text, :kind, :wake]
  @keep_days 90

  @doc "How many days an item that ended is kept."
  @spec keep_days() :: pos_integer()
  def keep_days, do: @keep_days

  @doc "The item the run `run_id` of `site_id` was woken for, or nil. One query."
  @spec of_run(String.t(), String.t()) :: t() | nil
  def of_run(run_id, site_id),
    do:
      __MODULE__
      |> Ash.Query.for_read(:of_run, %{run_id: run_id}, tenant: site_id, authorize?: false)
      |> Ash.read_one!()

  postgres do
    table "mishka_automation_bot_items"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :bot, on_delete: :delete
      reference :from, on_delete: :delete
      reference :run, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id, :id], all_tenants?: true
      index [:bot_id, :id], all_tenants?: true
      index [:bot_id, :taken_at], where: "taken_at IS NOT NULL", all_tenants?: true
      index [:from_id], where: "from_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true

      index [:id],
        name: "mishka_automation_bot_items_waiting_index",
        where: "state = 'waiting'",
        all_tenants?: true

      index [:ended_at], where: "ended_at IS NOT NULL", all_tenants?: true
    end
  end

  guardedstruct do
    auto_wire true
    field :text, :string, derives: "sanitize(trim) validate(string, not_empty, max_len=600)"
  end

  oban do
    triggers do
      trigger :begin do
        action :begin
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                state == :waiting and wake and (is_nil(not_before) or not_before <= now()) and
                  is_nil(bot.paused_at) and is_nil(bot.archived_at)
              )

        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :lost

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Bots.Workers.Begin)
        scheduler_module_name(MishkaAutomation.Bots.Schedulers.Begin)
      end

      trigger :sweep do
        action :sweep
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not is_nil(ended_at) and ended_at < ago(@keep_days, :day))
        queue(:automation)
        scheduler_cron("23 3 * * *")
        max_attempts(3)
        worker_module_name(MishkaAutomation.Bots.Workers.Sweep)
        scheduler_module_name(MishkaAutomation.Bots.Schedulers.Sweep)
      end
    end
  end

  actions do
    read :read do
      description "The items of the bots of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_run do
      description "The item a run was woken for, by its run."
      get? true
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id))
    end

    read :engine_read do
      description "The jobs' read: every site's items when no tenant is given (their schedulers), one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :say do
      description "Writes to a bot: work to do or a question. It wakes for it now, or reads it when something else wakes it."
      primary? true
      accept @said
      validate {TenantContext, require_master: false}
      change relate_actor(:from)
      validate MayAskBot
      change BotItemWakes
    end

    create :master_say do
      description "Writes to a bot of the site a master picks."
      accept [:site_id | @said]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change relate_actor(:from)
      validate MayAskBot
      change BotItemWakes
    end

    update :wake_now do
      description "Lets an item that waits begin by itself."
      require_atomic? false
      accept []
      change filter(expr(state == :waiting))
      change set_attribute(:wake, true)
      change set_attribute(:not_before, nil)
      change BotItemWakes
    end

    update :begin do
      description "The engine: the bot wakes for this item, when it may (`MishkaAutomation.Bots.Wakes.begin/1`)."
      require_atomic? false
      transaction? false
      accept []
      manual BeginWake
    end

    update :lost do
      description "The engine: the bot could not be woken for this item."
      require_atomic? false
      accept []
      change filter(expr(state == :waiting))
      change set_attribute(:state, :failed)
      change set_attribute(:ended_at, &DateTime.utc_now/0)

      change set_attribute(
               :note,
               gettext_noop("The bot could not be woken for it. Write to it again.")
             )
    end

    update :taken do
      description "The engine: the bot woke for this item, as this run."
      accept [:run_id]
      change filter(expr(state == :waiting))
      change set_attribute(:state, :taken)
      change set_attribute(:taken_at, &DateTime.utc_now/0)
      change set_attribute(:not_before, nil)
    end

    update :put_off do
      description "The engine: the bot has used its wakes of the day, so this item waits for the next."
      accept [:not_before]
      change filter(expr(state == :waiting))
    end

    update :finish do
      description "Its wake ended, or never began: how, the answer with its sources, and what it cost."
      require_atomic? false
      accept [:state, :answer, :sources, :note, :cost, :answered_by]
      validate one_of(:state, [:answered, :failed])
      change filter(expr(state in [:waiting, :taken]))
      change set_attribute(:ended_at, &DateTime.utc_now/0)
    end

    action :end_wake do
      description "A run ended (`:run_ended`): the item it was woken for ends as it did (`MishkaAutomation.Resources.Actions.EndWake`)."
      argument :signal, MishkaAutomation.Engine.Signals.RunEnded, allow_nil?: false
      run EndWake
    end

    destroy :sweep do
      description "Deletes an item that ended long ago."
    end
  end

  policies do
    bypass [action(:end_wake), signal_in(MishkaAutomation.Engine.Signals, :run_ended)] do
      authorize_if always()
    end

    bypass [
      action([:engine_read, :begin, :lost, :sweep]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    policy action([
             :of_run,
             :engine_read,
             :wake_now,
             :begin,
             :lost,
             :taken,
             :put_off,
             :finish,
             :end_wake,
             :sweep
           ]) do
      forbid_if always()
    end

    policy action_type(:create) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if expr(from_id == ^actor(:id))
      authorize_if {AccessPermissions, permissions: @knowledge}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [[nil, :site_id], "bots"], event: "item"
    publish_all :update, [[nil, :site_id], "bots"], event: "item"
    publish_all :destroy, [[nil, :site_id], "bots"], event: "item"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :text, :string do
      allow_nil? false
      public? true
      constraints max_length: 600
      description "What the person wrote."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :work
      constraints one_of: [:work, :question]
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :waiting
      constraints one_of: [:waiting, :taken, :answered, :failed]
    end

    attribute :wake, :boolean do
      allow_nil? false
      public? true
      default true
      description "Whether the bot wakes for it; off, it reads it when something else wakes it."
    end

    attribute :not_before, :utc_datetime_usec do
      public? true
      description "When the bot may wake again, once it used its wakes of the day."
    end

    attribute :taken_at, :utc_datetime_usec, public?: true
    attribute :ended_at, :utc_datetime_usec, public?: true

    attribute :answer, :string, public?: true, constraints: [max_length: 20_000]

    attribute :sources, {:array, :map} do
      allow_nil? false
      public? true
      default []
      description "The notes it answered from: each its `title` and its `address` on the admin."
    end

    attribute :note, :string do
      public? true
      constraints max_length: 2_000
      description "Why it has no answer, or what the answer leaves open."
    end

    attribute :cost, :decimal do
      public? true
      constraints min: 0
      description "What its wake cost, in US dollars."
    end

    attribute :answered_by, :map do
      allow_nil? false
      public? true
      default %{}

      description "Which model answered it and what that took, kept as its wake ended (`MishkaAutomation.Spend.AnsweredBy`)."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :bot, MishkaAutomation.Bot, allow_nil?: false, public?: true

    belongs_to :from, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who wrote it."
    end

    belongs_to :run, MishkaAutomation.Run do
      public? true
      read_action :read_any
      description "The wake that took it."
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :run_ended, :end_wake, delivery: {AshOban.Signals, queue: :automation}
    end
  end
end
