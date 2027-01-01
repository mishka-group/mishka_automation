# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BotItem do
  @moduledoc """
  One item of a bot's mailbox (#59, #58): what reached it, who sent it, and what became of it. The bot holds
  it, and in a team (`team_id`) the team's mailbox shows it. One bot holds an item at a time, and it is taken by one conditional
  write, so two takers never both have it.

  ## Its states

    * `waiting`: nobody took it yet. With `wake` it begins by itself (`:begin`), without it when
      something else wakes the bot. It also waits while the bot is paused or its team is held, and
      while `put_off_by` says why: its wakes of the day are used (until `not_before`), a budget is
      spent (`MishkaAutomation.Bots.Wakes.room/0` lets it go), or a person had it come back later;
    * `taken`: the bot woke for it: `run_id` is that wake, `taken_at` when;
    * `parts`: its bot handed parts of it on, and wakes for it again when all of them came back
      (`MishkaAutomation.Bots.Handoffs`);
    * `person`: it waits for a person, who took over the talk it belongs to
      (`MishkaAutomation.BotTalk`);
    * `answered`: with its `answer`, the `sources` it answered from
      (`MishkaAutomation.Bots.Sources`), and its `cost`; `answered_by` is the person who answered in
      the bot's place;
    * `failed`: `note` says why, and `limit` which cap it was, for an item of a chat;
    * `closed`: a person closed it without an answer.

  `MishkaAutomation.Bots.Wakes` moves it. A run that ends ends its item (`:end_wake`, on `:run_ended`). What
  a person did with it is in its `trail` (`MishkaAutomation.Bots.Mail`), and it stops the wake that goes.

  ## The same reason twice

  An item may carry a `wake_key`, the reason it woke for (a signal with its event, a schedule). While one with that
  key waits for the bot, a second is the same wake: its text takes the place of the first and
  `times` counts it.

  ## A part of another

  A bot in a team may hand parts of an item to other bots of it. Each is an item of the kind `:handoff` with this one as
  its `parent`, and `through` names the bots it came through (`MishkaAutomation.Bots.Handoffs`).

  ## A rule to keep

  An item of the kind `:rule` is kept as a `MishkaAutomation.BotRule` and answered as it comes, without a wake. Whoever
  answers in the bot's place may give it one with the answer. Nothing a chat writes becomes a rule.

  ## From a chat

  `:hear` is the door a chat writes through, by Automation alone: `talk`, `room` and `guest` name the talk, the room and the
  writer, and `from` is empty for a guest. See `MishkaAutomation.Bots.Mail`. An `event_key` says which message of which
  account it was, so a message told twice is one item, and `thread` and `message_id` where the answer goes. What
  comes of such an item is told to its chat in the transaction that ends it (`MishkaAutomation.Bots.Chat`).

  ## Who may do what

  Reading takes the bots area on the person's own site, and then their own items, or all of them for
  whoever may read the site's Knowledge and use every tool the bot had when it woke for it (`needs`,
  `MishkaAutomation.Resources.Checks.BotAnswers`), since an answer holds what those tools read. Writing one takes the
  write area; what the bot may use for whoever wrote is asked at each call (`MishkaAutomation.Hooks.BotGuest`), so
  nobody reaches through a bot what they may not reach themselves.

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

  alias MishkaAutomation.Resources.Actions.{BeginWake, BotHandoff, EndWake}

  alias MishkaAutomation.Resources.Changes.{
    BotItemArrives,
    BotItemMoves,
    BotItemParts,
    BotItemRule,
    BotItemSays,
    BotItemSwept,
    BotItemTells,
    BotItemWakes
  }

  alias MishkaAutomation.Resources.Checks.BotAnswers
  alias MishkaAutomation.Resources.Validations.{BotItemMove, MayAskBot}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  require Ash.Query

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]
  @readers ["admin:dashboard:automation:bots", "admin:api:automation:bots"] ++ @writers
  @said [:bot_id, :text, :kind, :wake]
  @event [:event_key, :thread, :message_id]
  @keep_days 90
  @most 600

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

  @open [:waiting, :taken, :parts, :person, :draft]

  @doc "The states of an item nobody finished yet."
  @spec open_states() :: [atom()]
  def open_states, do: @open

  @folders ~w(inbox working person later done sent)

  @doc "The folders of a team's mailbox: what waits for a bot, what one works on, what waits for a person, what comes back later, what ended today, and what went out to a chat."
  @spec folders() :: [String.t()]
  def folders, do: @folders

  @doc "The items of `query` that are in the folder `folder` of a mailbox of `site_id`; an unknown one is `inbox`."
  @spec in_folder(Ash.Query.t() | module(), String.t(), String.t() | nil) :: Ash.Query.t()
  def in_folder(query, "working", _site_id),
    do:
      Ash.Query.filter(
        query,
        state == :parts or
          (state == :taken and not exists(run.waits, kind == :decision and state == :open))
      )

  def in_folder(query, "person", _site_id),
    do:
      Ash.Query.filter(
        query,
        state in [:person, :draft] or
          (state == :taken and exists(run.waits, kind == :decision and state == :open))
      )

  def in_folder(query, "later", _site_id),
    do: Ash.Query.filter(query, state == :waiting and put_off_by == :person)

  def in_folder(query, "done", site_id) do
    today = MishkaAutomation.Bots.Wakes.today(site_id)
    Ash.Query.filter(query, ended_at >= ^today)
  end

  def in_folder(query, "sent", _site_id),
    do: Ash.Query.filter(query, state == :answered and not is_nil(event_key))

  def in_folder(query, _inbox, _site_id),
    do:
      Ash.Query.filter(query, state == :waiting and (is_nil(put_off_by) or put_off_by != :person))

  @doc "The wakes of `query`: all of them, those that asked a person (`asked`), or those that were stopped (`stopped`)."
  @spec wakes(Ash.Query.t() | module(), String.t() | nil) :: Ash.Query.t()
  def wakes(query, "asked"),
    do: Ash.Query.filter(query, not is_nil(taken_at) and exists(run.waits, kind == :decision))

  def wakes(query, "stopped"),
    do: Ash.Query.filter(query, not is_nil(taken_at) and state == :failed)

  def wakes(query, _all), do: Ash.Query.filter(query, not is_nil(taken_at))

  @doc "The folder an item, read with its `:asks`, lies in; one that ended lies in what is done."
  @spec folder_of(t()) :: String.t()
  def folder_of(%{state: :taken, asks: true}), do: "person"
  def folder_of(%{state: state}) when state in [:person, :draft], do: "person"
  def folder_of(%{state: state}) when state in [:taken, :parts], do: "working"
  def folder_of(%{state: :waiting, put_off_by: :person}), do: "later"
  def folder_of(%{state: :waiting}), do: "inbox"
  def folder_of(_ended), do: "done"

  postgres do
    table "mishka_automation_bot_items"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    identity_wheres_to_sql one_wake: "state = 'waiting'", one_event: "event_key IS NOT NULL"

    references do
      reference :site, on_delete: :delete
      reference :bot, on_delete: :delete
      reference :team, on_delete: :nilify
      reference :answered_by, on_delete: :nilify
      reference :from, on_delete: :delete
      reference :run, on_delete: :nilify
      reference :parent, on_delete: :delete
      reference :for_run, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id, :id], all_tenants?: true
      index [:bot_id, :id], all_tenants?: true
      index [:bot_id, :taken_at], where: "taken_at IS NOT NULL", all_tenants?: true
      index [:bot_id, :talk, :id], where: "talk IS NOT NULL", all_tenants?: true
      index [:bot_id, :guest, :id], where: "guest IS NOT NULL", all_tenants?: true
      index [:bot_id, :room, :id], where: "room IS NOT NULL", all_tenants?: true
      index [:team_id, :id], where: "team_id IS NOT NULL", all_tenants?: true
      index [:from_id], where: "from_id IS NOT NULL", all_tenants?: true
      index [:answered_by_id], where: "answered_by_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:parent_id], where: "parent_id IS NOT NULL", all_tenants?: true
      index [:for_run_id], where: "for_run_id IS NOT NULL", all_tenants?: true

      index [:id],
        name: "mishka_automation_bot_items_waiting_index",
        where: "state = 'waiting'",
        all_tenants?: true

      index [:ended_at], where: "ended_at IS NOT NULL", all_tenants?: true
    end
  end

  guardedstruct do
    auto_wire true
    field :text, :string, derives: "sanitize(trim) validate(string, not_empty, max_len=4000)"
  end

  oban do
    triggers do
      trigger :begin do
        action :begin
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                state == :waiting and wake and (is_nil(not_before) or not_before <= now()) and
                  (is_nil(put_off_by) or put_off_by != :budget) and
                  is_nil(bot.paused_at) and is_nil(bot.archived_at) and
                  not exists(bot.team.holds, true)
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

      trigger :gather do
        action :gather
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :parts and not exists(parts, is_nil(ended_at)))
        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)

        # Each part that ends asks for itself: of two at once, the last finds both ended.
        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key, :part]
          ]
        )

        worker_module_name(MishkaAutomation.Bots.Workers.Gather)
        scheduler_module_name(MishkaAutomation.Bots.Schedulers.Gather)
      end

      trigger :left_over do
        action :left_over
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(is_nil(ended_at) and not is_nil(parent_id) and parent.state != :parts)
        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Bots.Workers.LeftOver)
        scheduler_module_name(MishkaAutomation.Bots.Schedulers.LeftOver)
      end

      trigger :tell_step do
        action :tell_step
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                not is_nil(step_key) and not is_nil(ended_at) and is_nil(read_at) and
                  ended_at > ago(1, :day)
              )

        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Bots.Workers.TellStep)
        scheduler_module_name(MishkaAutomation.Bots.Schedulers.TellStep)
      end

      trigger :sweep do
        action :sweep
        read_action :engine_read
        use_tenant_from_record?(true)
        # An emptied one goes after a day: until then the limits of the day count it.
        where expr(
                (not is_nil(ended_at) and ended_at < ago(@keep_days, :day)) or
                  (not is_nil(forgotten_at) and forgotten_at < ago(1, :day))
              )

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

    read :master_get do
      description "Reads one item of any site by id: a master."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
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
      description "Writes to a bot: work to do, a question or a rule to keep. It wakes for it now, or reads it when something else wakes it; a rule wakes nobody."
      primary? true
      accept @said
      validate {TenantContext, require_master: false}
      change relate_actor(:from)
      validate MayAskBot
      validate string_length(:text, max: @most)
      change BotItemArrives
      change BotItemRule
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
      validate string_length(:text, max: @most)
      change BotItemArrives
      change BotItemRule
      change BotItemWakes
    end

    create :hear do
      description "Automation's own: something reached a bot from a chat, a schedule or a signal (`MishkaAutomation.Bots.Mail.hear/2`)."

      accept @said ++
               [:talk, :room, :guest, :guest_name, :wake_key, :from_id, :asks_first] ++
               [:chain, :touched] ++ @event

      validate {TenantContext, require_master: false}
      validate MayAskBot
      validate attribute_in(:kind, [:work, :question])
      upsert? true
      upsert_identity :one_wake
      upsert_fields [:text, :guest_name, :touched, :updated_at]
      change atomic_update(:times, expr(times + 1))
      change BotItemArrives
      change BotItemWakes
    end

    create :hand_on do
      description "Automation's own: a bot hands a part of an item to another bot of its team (`MishkaAutomation.Bots.Handoffs`)."

      accept [
        :bot_id,
        :team_id,
        :text,
        :parent_id,
        :through,
        :needs,
        :from_id,
        :guest,
        :guest_name,
        :room,
        :touched,
        :read_outside,
        :chain,
        :for_run_id,
        :max_cost
      ]

      change set_attribute(:kind, :handoff)
      change set_attribute(:wake, true)
      validate MayAskBot
      change BotItemWakes
    end

    create :for_step do
      description "Automation's own: what a step of a workflow gives a team (`MishkaAutomation.Bots.Errand`)."

      accept [
        :bot_id,
        :team_id,
        :text,
        :from_id,
        :touched,
        :chain,
        :for_run_id,
        :step_key,
        :max_cost
      ]

      change set_attribute(:kind, :work)
      change set_attribute(:wake, true)
      validate MayAskBot
      change BotItemWakes
    end

    update :tell_step do
      description "The engine: an item a workflow gave ended, so the step that waits for it hears of it."
      require_atomic? false
      accept []
      change BotItemTells
    end

    update :step_read do
      description "Automation's own: the step that gave it knows how it ended, or needs to know no more."
      accept []
      change set_attribute(:read_at, &DateTime.utc_now/0)
    end

    update :heard_outside do
      description "The engine: a wake for it read words from outside the site of its own accord, as an outside server's tool answers."
      accept []
      change set_attribute(:read_outside, true)
    end

    update :handed do
      description "Automation's own: its wake ended with parts handed on, so it waits for what comes back."
      require_atomic? false
      accept [:cost, :trail]
      change filter(expr(state == :taken))
      change set_attribute(:state, :parts)
    end

    update :came_back do
      description "Automation's own: everything it handed on came back, so its bot wakes for it once more."
      require_atomic? false
      accept []
      change filter(expr(state == :parts))
      change set_attribute(:state, :waiting)
      change set_attribute(:run_id, nil)
      change set_attribute(:wake, true)
      change BotItemWakes
    end

    update :gather do
      description "The engine: the parts of an item came back (`MishkaAutomation.Bots.Handoffs.gather/1`)."
      require_atomic? false
      transaction? false
      accept []
      manual {BotHandoff, do: :gather}
    end

    update :left_over do
      description "The engine: the item a part belongs to ended, so the part ends too (`MishkaAutomation.Bots.Handoffs.left_over/1`)."
      require_atomic? false
      transaction? false
      accept []
      manual {BotHandoff, do: :left_over}
    end

    update :answer do
      description "A person answers in the bot's place: what it was doing for this stops, and the talk is theirs until it is given back."
      require_atomic? false
      accept [:answer]
      require_attributes [:answer]
      argument :rule, :string, constraints: [max_length: 600]
      validate {TenantContext, require_master: false}
      validate string_length(:answer, max: 800)
      validate {BotItemMove, to: :answer}
      change {BotItemMoves, to: :answer}
      change {BotItemSays, by: :person}
      change BotItemParts
      change BotItemRule
    end

    update :master_answer do
      description "Answers in the place of a bot of any site: a master."
      require_atomic? false
      accept [:answer]
      require_attributes [:answer]
      argument :rule, :string, constraints: [max_length: 600]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate string_length(:answer, max: 800)
      validate {BotItemMove, to: :answer}
      change {BotItemMoves, to: :answer}
      change {BotItemSays, by: :person}
      change BotItemParts
      change BotItemRule
    end

    update :give do
      description "Hands an item to another bot of its team, with a few words, and wakes it."
      require_atomic? false
      accept [:bot_id]
      argument :words, :string, constraints: [max_length: 160]
      validate {TenantContext, require_master: false}
      validate {BotItemMove, to: :give}
      change {BotItemMoves, to: :give}
      change BotItemParts
      change BotItemWakes
    end

    update :master_give do
      description "Hands an item to another bot of its team, on any site: a master."
      require_atomic? false
      accept [:bot_id]
      argument :words, :string, constraints: [max_length: 160]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {BotItemMove, to: :give}
      change {BotItemMoves, to: :give}
      change BotItemParts
      change BotItemWakes
    end

    update :send_on do
      description "Hands an item that is not this team's job to the lead of another team of the site, with a few words, and wakes it."
      require_atomic? false
      accept [:team_id]
      require_attributes [:team_id]
      argument :words, :string, constraints: [max_length: 160]
      validate {TenantContext, require_master: false}
      validate {BotItemMove, to: :send_on}
      change {BotItemMoves, to: :send_on}
      change BotItemParts
      change BotItemWakes
    end

    update :master_send_on do
      description "Hands an item of any site to another team of that site: a master."
      require_atomic? false
      accept [:team_id]
      require_attributes [:team_id]
      argument :words, :string, constraints: [max_length: 160]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {BotItemMove, to: :send_on}
      change {BotItemMoves, to: :send_on}
      change BotItemParts
      change BotItemWakes
    end

    update :later do
      description "Has an item come back at a time, or, without one, when something else wakes the bot."
      require_atomic? false
      accept [:not_before]
      validate {TenantContext, require_master: false}
      validate {BotItemMove, to: :later}
      change {BotItemMoves, to: :later}
      change BotItemParts
    end

    update :master_later do
      description "Has an item of any site come back later: a master."
      require_atomic? false
      accept [:not_before]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {BotItemMove, to: :later}
      change {BotItemMoves, to: :later}
      change BotItemParts
    end

    update :close do
      description "Ends an item that is not the bot's job, without an answer; whoever wrote it is told, with `say` in a person's own words, unless `tell` is off."
      require_atomic? false
      accept []
      argument :say, :string, constraints: [max_length: 800]
      argument :words, :string, constraints: [max_length: 160]
      argument :tell, :boolean, allow_nil?: false, default: true
      validate {TenantContext, require_master: false}
      validate {BotItemMove, to: :close}
      change {BotItemMoves, to: :close}
      change {BotItemSays, by: :person}
      change BotItemParts
    end

    update :master_close do
      description "Ends an item of any site without an answer: a master."
      require_atomic? false
      accept []
      argument :say, :string, constraints: [max_length: 800]
      argument :words, :string, constraints: [max_length: 160]
      argument :tell, :boolean, allow_nil?: false, default: true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {BotItemMove, to: :close}
      change {BotItemMoves, to: :close}
      change {BotItemSays, by: :person}
      change BotItemParts
    end

    update :reopen do
      description "Opens an item that ended again: the bot takes it once more."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate {BotItemMove, to: :reopen}
      change {BotItemMoves, to: :reopen}
      change BotItemParts
      change BotItemWakes
    end

    update :master_reopen do
      description "Opens an item of any site again: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {BotItemMove, to: :reopen}
      change {BotItemMoves, to: :reopen}
      change BotItemParts
      change BotItemWakes
    end

    update :send do
      description "Sends the reply a bot has ready, as the bot: it goes where the question was asked."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate {BotItemMove, to: :send}
      change {BotItemMoves, to: :send}
      change {BotItemSays, by: :person}
      change BotItemParts
    end

    update :master_send do
      description "Sends the reply a bot of any site has ready: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {BotItemMove, to: :send}
      change {BotItemMoves, to: :send}
      change {BotItemSays, by: :person}
      change BotItemParts
    end

    update :reword do
      description "Changes the reply a bot has ready; it still waits to be sent."
      require_atomic? false
      accept [:answer]
      require_attributes [:answer]
      validate {TenantContext, require_master: false}
      validate string_length(:answer, max: 800)
      validate {BotItemMove, to: :reword}
      change {BotItemMoves, to: :reword}
    end

    update :master_reword do
      description "Changes the reply a bot of any site has ready: a master."
      require_atomic? false
      accept [:answer]
      require_attributes [:answer]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate string_length(:answer, max: 800)
      validate {BotItemMove, to: :reword}
      change {BotItemMoves, to: :reword}
    end

    update :drop do
      description "Drops the reply a bot has ready: nothing is sent, and whoever asked gets no answer."
      require_atomic? false
      accept []
      argument :words, :string, constraints: [max_length: 160]
      validate {TenantContext, require_master: false}
      validate {BotItemMove, to: :drop}
      change {BotItemMoves, to: :drop}
      change BotItemParts
    end

    update :master_drop do
      description "Drops the reply a bot of any site has ready: a master."
      require_atomic? false
      accept []
      argument :words, :string, constraints: [max_length: 160]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {BotItemMove, to: :drop}
      change {BotItemMoves, to: :drop}
      change BotItemParts
    end

    update :to_person do
      description "Automation's own: an item waits for a person: they have its talk, or its bot is stuck."
      require_atomic? false
      accept [:cost, :trail]
      change BotItemParts
      change filter(expr(state in [:waiting, :taken, :parts]))
      change set_attribute(:state, :person)
      change set_attribute(:put_off_by, nil)
      change set_attribute(:not_before, nil)
      change set_attribute(:run_id, nil)
    end

    update :pass do
      description "Automation's own: an item goes to another bot, with its bot's move or its team's end."
      require_atomic? false
      accept [:bot_id, :team_id, :cost, :trail]
      change BotItemParts
      change filter(expr(state in ^@open))
      change set_attribute(:state, :waiting)
      change set_attribute(:answer, nil)
      change set_attribute(:sources, [])
      change set_attribute(:wake_key, nil)
      change set_attribute(:run_id, nil)
      change set_attribute(:wakes, 0)
      change BotItemWakes
    end

    update :to_team do
      description "Automation's own: an open item is in the mailbox of the team its bot is in now."
      accept [:team_id]
    end

    update :wake_now do
      description "Lets an item that waits begin by itself."
      require_atomic? false
      accept []
      change filter(expr(state == :waiting))
      change set_attribute(:wake, true)
      change set_attribute(:not_before, nil)
      change set_attribute(:put_off_by, nil)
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

      change BotItemParts
      change BotItemSays
    end

    update :taken do
      description "The engine: the bot woke for this item, as this run, with these tools."
      accept [:run_id, :needs]
      change filter(expr(state == :waiting))
      change set_attribute(:state, :taken)
      change set_attribute(:taken_at, &DateTime.utc_now/0)
      change atomic_update(:wakes, expr(wakes + 1))
      change set_attribute(:not_before, nil)
      change set_attribute(:put_off_by, nil)
    end

    update :put_off do
      description "The engine: the bot has used its wakes of the day, or a budget is spent, so this item waits."
      accept [:not_before, :put_off_by]
      change filter(expr(state == :waiting))
    end

    update :finish do
      description "Its wake ended, or never began: how, the answer with its sources, and what it cost."
      require_atomic? false
      accept [:state, :answer, :sources, :note, :cost, :limit, :trail]
      argument :alone?, :boolean, default: false
      validate one_of(:state, [:answered, :failed, :closed])
      change BotItemParts
      change BotItemSays
      change filter(expr(state in ^@open))
      change set_attribute(:ended_at, &DateTime.utc_now/0)
    end

    update :ready do
      description "Its wake ended with an answer the bot may not send by itself: it waits until a person sends it or drops it."
      require_atomic? false
      accept [:answer, :sources, :cost, :note]
      change filter(expr(state == :taken))
      change set_attribute(:state, :draft)
    end

    action :end_wake do
      description "A run ended (`:run_ended`): the item it was woken for ends as it did (`MishkaAutomation.Resources.Actions.EndWake`)."
      argument :signal, MishkaAutomation.Engine.Signals.RunEnded, allow_nil?: false
      run EndWake
    end

    update :introduced do
      description "Automation's own: the first words of the bot to this writer said that it is one (`MishkaAutomation.Bots.Chat`)."
      accept []
      change set_attribute(:introduced, true)
    end

    update :forget do
      description "Automation's own: whoever wrote it in a chat asked to be forgotten, so nothing they wrote and nothing they were answered stays (`MishkaAutomation.Bots.Forget`)."
      accept [:text]

      change atomic_update(
               :state,
               expr(if state in ^@open, do: :closed, else: state)
             )

      change atomic_update(
               :ended_at,
               expr(if is_nil(ended_at), do: now(), else: ended_at)
             )

      change set_attribute(:forgotten_at, &DateTime.utc_now/0)
      change set_attribute(:answer, nil)
      change set_attribute(:note, nil)
      change set_attribute(:sources, [])
      change set_attribute(:trail, [])
      change set_attribute(:guest_name, nil)
      change set_attribute(:thread, nil)
      change set_attribute(:message_id, nil)
      change set_attribute(:wake_key, nil)
      change set_attribute(:introduced, false)
    end

    destroy :sweep do
      description "Deletes an item that ended long ago, or whose writer asked to be forgotten."
      require_atomic? false
      change BotItemSwept
    end
  end

  policies do
    bypass [action(:end_wake), signal_in(MishkaAutomation.Engine.Signals, :run_ended)] do
      authorize_if always()
    end

    bypass [
      action([
        :engine_read,
        :begin,
        :lost,
        :gather,
        :left_over,
        :tell_step,
        :introduced,
        :forget,
        :sweep
      ]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    policy action([
             :hear,
             :hand_on,
             :handed,
             :came_back,
             :gather,
             :left_over,
             :for_step,
             :tell_step,
             :step_read,
             :heard_outside,
             :to_person,
             :pass,
             :to_team,
             :of_run,
             :engine_read,
             :wake_now,
             :begin,
             :lost,
             :taken,
             :put_off,
             :finish,
             :ready,
             :end_wake,
             :introduced,
             :forget,
             :sweep
           ]) do
      forbid_if always()
    end

    policy action_type([:create, :update]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type([:read, :update]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type([:read, :update]) do
      authorize_if expr(from_id == ^actor(:id))
      authorize_if BotAnswers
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
      constraints max_length: 4000
      description "What the person wrote."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :work
      constraints one_of: [:work, :question, :rule, :handoff]

      description "Work to do, a question, a rule to keep (`MishkaAutomation.BotRule`), or a part another bot handed on."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :waiting

      constraints one_of: [
                    :waiting,
                    :taken,
                    :parts,
                    :person,
                    :draft,
                    :answered,
                    :failed,
                    :closed
                  ]
    end

    attribute :through, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      constraints nil_items?: false, max_length: 3

      description "The bots a part came through, the first one first. How many there are is how deep it is."
    end

    attribute :wakes, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "How many times its bot woke for it since a person last moved it."
    end

    attribute :touched, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "The marks of words from outside it was given with (`MishkaAutomation.Guard.Words.through/2`); its wake begins with them. What a chat brought needs none here."
    end

    attribute :read_outside, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether a wake for it, or for a part of it, read more words from outside the site (`MishkaAutomation.Guard.Words`)."
    end

    attribute :chain, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0

      description "How deep its wakes are in a chain of workflows that start each other (`MishkaAutomation.Engine.Origin`)."
    end

    attribute :step_key, :string do
      public? true
      constraints max_length: 300
      description "The step of a run that gave it and waits for it."
    end

    attribute :read_at, :utc_datetime_usec do
      public? true
      description "When the step that gave it read how it ended."
    end

    attribute :wake, :boolean do
      allow_nil? false
      public? true
      default true
      description "Whether the bot wakes for it; off, it reads it when something else wakes it."
    end

    attribute :not_before, :utc_datetime_usec do
      public? true
      description "When the bot may wake for it, once it was put off."
    end

    attribute :put_off_by, :atom do
      public? true
      constraints one_of: [:wakes, :budget, :person, :quiet]

      description "Why it was put off: the bot used its wakes of the day, a budget is spent, a person had it come back later, or its team has its quiet hours."
    end

    attribute :talk, :string do
      public? true
      constraints max_length: 200

      description "Which talk it belongs to: one writer with one bot. A person may take a talk over."
    end

    attribute :room, :string do
      public? true
      constraints max_length: 200

      description "The room of a chat it came from, for one that was heard the id of its `MishkaAutomation.ChannelRoom`."
    end

    attribute :event_key, :string do
      constraints max_length: 100

      description "The message of a chat it is, by the account and a hash of its event: told twice, it is one item."
    end

    attribute :thread, :string do
      constraints max_length: 200
      description "The platform's id of the thread its answer goes in."
    end

    attribute :message_id, :string do
      constraints max_length: 200
      description "The platform's id of the message its answer answers."
    end

    attribute :guest, :string do
      public? true
      constraints max_length: 300
      description "Whoever wrote it in a chat with no account of the site, by the chat's own id."
    end

    attribute :guest_name, :string, public?: true, constraints: [max_length: 200]

    attribute :introduced, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether its answer told the writer that a bot answers, how to reach a person and how to be forgotten."
    end

    attribute :forgotten_at, :utc_datetime_usec do
      public? true

      description "When whoever wrote it asked to be forgotten: it is empty since then, and goes a day later."
    end

    attribute :wake_key, :string do
      public? true
      constraints max_length: 200
      description "The reason it wakes the bot for; the same one twice is one wake."
    end

    attribute :times, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1
      description "How often its reason came while it waited."
    end

    attribute :limit, :atom do
      public? true
      constraints one_of: [:guest, :room, :day, :busy]

      description "The cap an item of a chat met; `note` is then the sentence the writer is answered."
    end

    attribute :asks_first, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether its answer waits until a person sends it: the bots may not write by themselves where it was asked."
    end

    attribute :needs, {:array, :string} do
      allow_nil? false
      default []

      description "The permissions its bot's tools took when it woke: who may read an answer that another person asked for."
    end

    attribute :trail, {:array, :map} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 50
      description "What people did with it: each `at`, `did`, `who` and `words`."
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

    attribute :max_cost, :decimal do
      public? true
      constraints min: 0

      description "What all the work a team does for its run may cost, in US dollars, by the limits of that run; nil: no limit but the team's."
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

    belongs_to :bot, MishkaAutomation.Bot do
      allow_nil? false
      public? true
      read_action :read_any
    end

    belongs_to :from, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who wrote it."
    end

    belongs_to :team, MishkaAutomation.BotTeam do
      public? true
      read_action :read_any
      description "The team whose mailbox it is in."
    end

    belongs_to :answered_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "The person who answered it in the bot's place."
    end

    belongs_to :parent, MishkaAutomation.BotItem do
      public? true
      description "The item this is a part of, when a bot handed it on."
    end

    belongs_to :for_run, MishkaAutomation.Run do
      public? true
      read_action :read_any
      description "The run whose step gave it, or gave what it is a part of."
    end

    has_many :parts, MishkaAutomation.BotItem do
      destination_attribute :parent_id
      public? true
      sort id: :asc
      description "What was handed on of it."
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

  identities do
    identity :one_wake, [:bot_id, :wake_key], where: expr(state == :waiting)
    identity :one_step, [:step_key]
    identity :one_event, [:event_key], where: expr(not is_nil(event_key))
  end
end
