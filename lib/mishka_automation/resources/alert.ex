# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Alert do
  @moduledoc """
  An alert on the Control room's log (#122, "New alert"): it tells people in their bell when the
  log shows a pattern. An alert never stops or pauses a run; budgets and levels do that.

  The rule: lines of one `source` (nil: any) at `level` and up (`"warn"` or `"error"`), whose
  message holds `contains` (nil: any message), more than `more_than` of them within `within`
  minutes. `people` are told, people of the alert's site or masters, in each way `deliver` names
  (`MishkaAutomation.Alert.Deliver`): their bell (the default), a decision card on Decisions, or a
  target a plugin adds on `"automation:alert:deliver"`; the one who makes it is `user_id`.

  Every minute the `:check` trigger reads every alert that is neither `muted` nor snoozed
  (`snoozed_until` still ahead) and counts its matching lines (`MishkaAutomation.Alert.Watch`, one
  count each). Over its line, it tells its people once for each window (`told_at`). With `quiet`,
  in its quiet window it tells nobody and keeps how many windows went over (`held`), and the first
  check after it sends one message with them. The window is the alert's own: `quiet_from` to
  `quiet_to` (22:00 to 07:00 by default, one crossing midnight belonging to the day it starts on),
  on the days of `quiet_days` (every day by default), until `quiet_until` (no end by default), in
  the site's time zone (`MishkaAutomation.Alert.Watch`). Its form's "Customize" opens it.

  With the source `"receipt"` it counts saved agent receipts (`MishkaAutomation.Alert.OnReceipts`,
  #84), by `operation`, `receipt_status` and `stage`, for people who may read them; its `level`
  follows from the status, and it goes by no message.

  `people` are people of the alert's site; a master may also name masters
  (`MishkaAutomation.Resources.Validations.SitePeople`, `masters: :to_masters`), and the form
  offers no one else (`MishkaAutomationWeb.Pickers.people/2`). `deliver` names only targets
  delivered now (`MishkaAutomation.Resources.Validations.DeliverTargets`).

  ## One site each

  An alert is of one site (`site_id`, Ash's attribute multitenancy). Each write has a site action,
  run with the person's own site (or a master's picked site) as the tenant, and a master action
  run with no tenant (`:master_create`, `:master_set`, `:master_destroy`; `MishkaAutomation.Scope`
  picks one). A site reads its own with `:list`; a master on All sites reads every site's with
  `:master_list`.

  Who may make, mute, snooze or delete one is who may read the run log: the run or workflow area
  of Automation.

  Every change a person makes, and every check that tells someone or keeps a window, is broadcast
  on its site's `automation:alert:<site>:changed` (`MishkaAutomation.Topics.alerts/1`). A check
  that changes nothing broadcasts nothing.

  ## Telemetry

    * `[:mishka_cms, :automation_alert, :told]` once its people are told, with the measurement
      `:lines` (the matching lines, or the windows kept overnight) and the metadata `:alert_id`,
      `:site_id` and `:held?` (the morning's message).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban, MishkaGervaz.Resource, GuardedStruct.AshResource],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Alert.{OnReceipts, Watch}
  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Resources.Changes.ReceiptRule
  alias MishkaAutomation.Resources.Validations.{DeliverTargets, SitePeople}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @areas [
    "admin:dashboard:automation:run",
    "admin:api:automation:run",
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow"
  ]
  @fields [
    :name,
    :source,
    :level,
    :contains,
    :operation,
    :receipt_status,
    :stage,
    :more_than,
    :within,
    :people,
    :deliver,
    :quiet,
    :quiet_from,
    :quiet_to,
    :quiet_days,
    :quiet_until
  ]
  @sources ~w(run step model tool check decision channel agent receipt system)

  postgres do
    table "mishka_automation_alerts"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    migration_defaults deliver: ~S|["bell"]|,
                       quiet_days: ~S|["mon", "tue", "wed", "thu", "fri", "sat", "sun"]|

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:user_id], where: "user_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :check do
        action :check
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not muted and (is_nil(snoozed_until) or snoozed_until < now()))
        queue(:automation)
        worker_priority(3)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(2)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Engine.Workers.CheckAlert)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.CheckAlert)
      end
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :new_alert
      end

      source do
        actions do
          create {:master_create, :create}
          read :read
        end

        access :update, false
      end

      groups do
        group :rule do
          fields [
            :site_id,
            :name,
            :source,
            :level,
            :contains,
            :operation,
            :receipt_status,
            :stage,
            :more_than,
            :within
          ]

          ui do
            columns 2
          end
        end

        group :tell do
          fields [:people, :deliver, :quiet]

          ui do
            columns 2
          end
        end

        group :quiet_window do
          fields [:quiet_from, :quiet_to, :quiet_days, :quiet_until]
          collapsed true

          ui do
            class ~S"m-0 border-0 p-0 [form:has(input[data-customizes=quiet\_window]:not(:checked))_&]:hidden"
            columns 2
          end
        end
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          restricted true
          show_on :create
          display_field :name
          search_field :name
          mode :search

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 60

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Tool errors on the shop") end
          end
        end

        field :source, :select do
          default ""
          options &MishkaAutomation.Alert.source_options/0
          marks_dirty false

          ui do
            label fn -> dgettext("mishka_gervaz", "Source") end
            description fn -> dgettext("mishka_gervaz", "Which kind of event it watches.") end
          end
        end

        field :level, :select do
          required true
          default "error"
          options &MishkaAutomation.Alert.level_options/0
          visible &MishkaAutomation.Alert.of_lines?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Level") end
          end
        end

        field :contains, :text do
          max_length 120
          visible &MishkaAutomation.Alert.of_lines?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "The message contains") end
            placeholder "401"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Leave empty to match every event of the source and level."
              )
            end
          end
        end

        field :operation, :select do
          options &OnReceipts.operation_options/0
          mode :search
          page_size 20
          visible &MishkaAutomation.Alert.of_receipts?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Operation") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "What the CMS checks after a tool changed something, whatever the tool answered."
              )
            end
          end
        end

        field :receipt_status, :select do
          default "failed"
          options &OnReceipts.status_options/0
          visible &MishkaAutomation.Alert.of_receipts?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Status") end
          end
        end

        field :stage, :select do
          default ""
          options &OnReceipts.stage_options/0
          visible &MishkaAutomation.Alert.of_receipts?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Stage that did not pass") end
          end
        end

        field :more_than, :number do
          required true
          default 3
          min 0
          max 1000

          ui do
            label fn -> dgettext("mishka_gervaz", "More than") end
            description fn -> dgettext("mishka_gervaz", "0 tells at the first one.") end
            suffix fn -> dgettext("mishka_gervaz", "events") end
          end
        end

        field :within, :number do
          required true
          default 5
          min 1
          max 1440

          ui do
            label fn -> dgettext("mishka_gervaz", "Within") end
            suffix fn -> dgettext("mishka_gervaz", "minutes") end
          end
        end

        field :people, :relation do
          required true
          resource MishkaCmsCore.Accounts.User
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search_multi
          load_action :picker_read
          depends_on :site_id
          load &MishkaAutomationWeb.Pickers.people/2

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Tell") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people of this site by email") end
            empty_text fn -> dgettext("mishka_gervaz", "Nobody of this site matches") end
            disabled_prompt fn -> dgettext("mishka_gervaz", "Pick a site first") end
          end
        end

        field :deliver, :multi_select do
          required true
          default ["bell"]
          page_size 5
          options &MishkaAutomation.Alert.deliver_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A decision card waits in Decisions for the people above until one answers it."
              )
            end
          end
        end

        field :quiet, :toggle do
          default true

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Quiet hours") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "What it finds then is kept and sent as one message in the morning."
              )
            end

            extra fn state ->
              %{
                label: MishkaAutomation.Alert.quiet_label(state),
                note: MishkaAutomation.Alert.quiet_note(state),
                customize: :quiet_window
              }
            end
          end
        end

        field :quiet_from, :time do
          required true
          default ~T[22:00:00]

          ui do
            label fn -> dgettext("mishka_gervaz", "Quiet from") end
            step 15
          end
        end

        field :quiet_to, :time do
          required true
          default ~T[07:00:00]

          ui do
            label fn -> dgettext("mishka_gervaz", "Until the time") end
            step 15

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Earlier than the start runs into the next morning; the same time is the whole day."
              )
            end
          end
        end

        field :quiet_days, :multi_select do
          required true
          default ~w(mon tue wed thu fri sat sun)
          options &MishkaAutomation.Alert.day_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "On the days") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A window that runs past midnight counts on the day it starts."
              )
            end
          end
        end

        field :quiet_until, :date do
          min &MishkaAutomation.SiteClock.page_today/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Stop the quiet hours after") end

            description fn ->
              dgettext("mishka_gervaz", "Leave empty to keep them with no end.")
            end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Create the alert") end
          loading_label fn -> dgettext("mishka_gervaz", "Creating…") end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=60)"

    field :contains, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=120])"

    field :source, :string,
      derives:
        "validate(optional=[enum=String[run::step::model::tool::check::decision::channel::agent::receipt::system]])"

    field :level, :string, derives: "validate(enum=String[warn::error])"

    field :receipt_status, :string,
      derives: "validate(optional=[enum=String[failed::partial::open]])"
  end

  actions do
    defaults [:read]

    read :list do
      description "The alerts of one site, by name: the Control room's log."
      validate {TenantContext, require_master: false}
      prepare build(sort: [name: :asc, id: :asc], load: [:made_by_text])
    end

    read :master_list do
      description "The alerts of every site, by name: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      prepare build(sort: [name: :asc, id: :asc], load: [:made_by_text, site: [:name]])
    end

    read :engine_read do
      description "The `:check` trigger's read: every site's alerts when no tenant is given (its scheduler), one site's when it is (its worker)."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :create do
      description "Makes an alert of the person's own site."
      primary? true
      accept @fields
      validate {TenantContext, require_master: false}

      validate present(:people),
        message: dgettext_noop("mishka_gervaz", "Pick at least one person.")

      validate {SitePeople, masters: :to_masters}
      validate DeliverTargets
      change ReceiptRule
      change relate_actor(:user, allow_nil?: true)
    end

    create :master_create do
      description "Makes an alert of the site `site_id`: a master."
      accept [:site_id | @fields]
      validate present(:site_id)
      validate {TenantContext, require_master: true}

      validate present(:people),
        message: dgettext_noop("mishka_gervaz", "Pick at least one person.")

      change TenantFromSite
      validate {SitePeople, masters: :to_masters}
      validate DeliverTargets
      change ReceiptRule
      change relate_actor(:user, allow_nil?: true)
    end

    update :set do
      description "Mutes, unmutes, snoozes or wakes an alert."
      accept [:muted, :snoozed_until]
      validate {TenantContext, require_master: false}
    end

    update :master_set do
      description "Mutes, unmutes, snoozes or wakes an alert of any site: a master."
      require_atomic? false
      accept [:muted, :snoozed_until]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
    end

    update :check do
      description "Counts the alert's lines and tells its people when they are over its line."
      require_atomic? false
      change MishkaAutomation.Resources.Changes.CheckAlert
    end

    destroy :destroy do
      description "Deletes an alert; the log's lines stay."
      primary? true
      validate {TenantContext, require_master: false}
    end

    destroy :master_destroy do
      description "Deletes an alert of any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
    end
  end

  policies do
    bypass [action([:engine_read, :check]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:engine_read, :check]) do
      forbid_if always()
    end

    policy always() do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:alert"

    publish_all :create, [:site_id, "changed"]
    publish_all :destroy, [:site_id, "changed"]
    publish :set, [:site_id, "changed"]
    publish :master_set, [:site_id, "changed"]

    publish :check, [:site_id, "changed"], filter: &MishkaAutomation.Alert.changed?/1
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string do
      public? true
      allow_nil? false
      constraints max_length: 60, trim?: true
      description "What the alert is called."
    end

    attribute :source, :string do
      public? true
      constraints match: ~r/\A(run|step|model|tool|check|decision|channel|agent|receipt|system)\z/
      description "The source of the lines it watches; nil: any source."
    end

    attribute :level, :string do
      public? true
      allow_nil? false
      default "error"
      constraints match: ~r/\A(warn|error)\z/
      description "The lowest level it watches: warnings and errors, or errors only."
    end

    attribute :contains, :string do
      public? true
      constraints max_length: 120, trim?: true
      description "Words the message holds; nil: any message."
    end

    attribute :operation, :string do
      public? true
      constraints max_length: 200, trim?: true
      description "Of an alert on receipts: the one operation it watches; nil: any."
    end

    attribute :receipt_status, :string do
      public? true
      constraints match: ~r/\A(failed|partial|open)\z/

      description "Of an alert on receipts: `failed`, `partial` (failed or partly verified) or `open` (anything not verified)."
    end

    attribute :stage, :string do
      public? true
      constraints max_length: 40, match: ~r/\A[a-z_]+\z/

      description "Of an alert on receipts: the kind of stage that did not pass, such as `db_read_back`; nil: any."
    end

    attribute :more_than, :integer do
      public? true
      allow_nil? false
      default 3
      constraints min: 0, max: 1000

      description "Its line: more than this many matching lines tell its people; 0, the first one."
    end

    attribute :within, :integer do
      public? true
      allow_nil? false
      default 5
      constraints min: 1, max: 1440
      description "The window, in minutes, the matching lines are counted in."
    end

    attribute :people, {:array, :uuid} do
      public? true
      allow_nil? false
      default []
      constraints max_length: 50
      description "The people told in their bell."
    end

    attribute :deliver, {:array, :string} do
      public? true
      allow_nil? false
      default ["bell"]

      constraints max_length: 10,
                  min_length: 1,
                  items: [max_length: 60, match: ~r/\A[a-z][a-z0-9_.:-]*\z/]

      description "Where it goes: `bell`, `card` (a decision card), or a target a plugin adds (`MishkaAutomation.Alert.Deliver`)."
    end

    attribute :quiet, :boolean do
      public? true
      allow_nil? false
      default true

      description "Tells nobody in its quiet window (`quiet_from`, `quiet_to`, `quiet_days`, `quiet_until`) and sends it after."
    end

    attribute :quiet_from, :time do
      public? true
      allow_nil? false
      default ~T[22:00:00]
      description "When its quiet window starts each day, in the site's zone."
    end

    attribute :quiet_to, :time do
      public? true
      allow_nil? false
      default ~T[07:00:00]

      description "When its quiet window ends; earlier than `quiet_from` runs into the next morning, the same time is the whole day."
    end

    attribute :quiet_days, {:array, :string} do
      public? true
      allow_nil? false
      default ~w(mon tue wed thu fri sat sun)

      constraints min_length: 1,
                  max_length: 7,
                  items: [match: ~r/\A(mon|tue|wed|thu|fri|sat|sun)\z/]

      description "The days a quiet window starts on (`MishkaAutomation.Alert.Watch.days/0`)."
    end

    attribute :quiet_until, :date do
      public? true
      description "The last day a quiet window starts on, in the site's zone; nil: no end."
    end

    attribute :muted, :boolean do
      public? true
      allow_nil? false
      default false
      description "A muted alert is not checked until it is unmuted."
    end

    attribute :snoozed_until, :utc_datetime_usec do
      public? true
      description "Not checked until then."
    end

    attribute :told_at, :utc_datetime_usec do
      public? true
      description "When its people were last told."
    end

    attribute :held, :integer do
      public? true
      allow_nil? false
      default 0
      description "The windows over its line kept in quiet hours, sent in the morning."
    end

    attribute :held_at, :utc_datetime_usec do
      public? true
      description "When the last window was kept in quiet hours."
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "Who made it."
    end
  end

  calculations do
    calculate :made_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :user_id} do
      description "Who made it, as the reader may read them; nil when the account is gone."
    end
  end

  @doc "The sources an alert may watch, with the choice of any source first, for its form."
  @spec source_options() :: [{String.t(), String.t()}]
  def source_options do
    [{dgettext("mishka_gervaz", "Any source"), ""}] ++
      Enum.map(@sources, &{Watch.source_label(&1), &1})
  end

  @doc "Whether the form's alert counts receipts, for the fields only such an alert has."
  @spec of_receipts?(map()) :: boolean()
  def of_receipts?(state),
    do: MishkaAutomationWeb.FormState.value(state, :source, "") == OnReceipts.source()

  @doc "Whether the form's alert counts lines of the log: its level and its words."
  @spec of_lines?(map()) :: boolean()
  def of_lines?(state), do: not of_receipts?(state)

  @doc """
  Where an alert may go, for its form: the bell, a decision card and the targets installed
  plugins add for the form's site and its person (`MishkaAutomation.Alert.Deliver.targets/2`),
  nothing else.
  """
  @spec deliver_options(map()) :: [{String.t(), String.t()}]
  def deliver_options(state) do
    site_id = MishkaAutomationWeb.Pickers.site_id(state)

    for target <- MishkaAutomation.Alert.Deliver.targets(site_id, Map.get(state, :current_user)),
        do: {target.label, target.key}
  end

  @doc "The days a quiet window may repeat on, Monday first, for its form."
  @spec day_options() :: [{String.t(), String.t()}]
  def day_options,
    do: for(day <- Watch.days(), do: {Watch.day_label(day), day})

  @doc """
  The quiet window the alert's form holds now, in words, for its toggle ("Quiet between 22:00
  and 07:00, on weekdays"): `MishkaAutomation.Alert.Watch.quiet_words/1` of the form's values, the
  defaults for those it does not hold or holds in a shape that is not yet a time or a day. While
  the toggle is off it says the alert tells at any hour.
  """
  @spec quiet_label(map()) :: String.t()
  def quiet_label(state) do
    Watch.quiet_words(%{
      quiet: form_value(state, :quiet, &on?/1),
      quiet_from: form_value(state, :quiet_from, &time/1),
      quiet_to: form_value(state, :quiet_to, &time/1),
      quiet_days: form_value(state, :quiet_days, &days/1),
      quiet_until: form_value(state, :quiet_until, &date/1)
    })
  end

  @doc """
  The line under the quiet toggle for what the form holds now: while on, that what goes over the
  line in its window waits for one morning message; while off, that it tells at once.
  """
  @spec quiet_note(map()) :: String.t()
  def quiet_note(state) do
    case form_value(state, :quiet, &on?/1) do
      false ->
        dgettext("mishka_gervaz", "It tells its people as soon as it goes over its line.")

      _on ->
        dgettext(
          "mishka_gervaz",
          "What it finds then is kept and sent as one message in the morning."
        )
    end
  end

  defp form_value(%{form: %Phoenix.HTML.Form{} = form}, field, cast),
    do: form |> Phoenix.HTML.Form.input_value(field) |> cast.()

  defp form_value(_state, _field, _cast), do: nil

  defp on?(value) when value in [false, "false"], do: false
  defp on?(_value), do: true

  defp time(%Time{} = time), do: time

  defp time(value) when is_binary(value) do
    case value |> MishkaGervaz.Form.Types.Field.Time.with_seconds() |> Time.from_iso8601() do
      {:ok, time} -> time
      {:error, _not_a_time} -> nil
    end
  end

  defp time(_none), do: nil

  defp days(values) when is_list(values) do
    picked = Enum.map(values, &to_string/1)

    case Enum.filter(Watch.days(), &(&1 in picked)) do
      [] -> nil
      days -> days
    end
  end

  defp days(_none), do: nil

  defp date(%Date{} = date), do: date

  defp date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _not_a_date} -> nil
    end
  end

  defp date(_none), do: nil

  @doc "The two levels an alert may watch, for its form."
  @spec level_options() :: [{String.t(), String.t()}]
  def level_options do
    [
      {dgettext("mishka_gervaz", "Errors only"), "error"},
      {dgettext("mishka_gervaz", "Warnings and errors"), "warn"}
    ]
  end

  @doc false
  def changed?(%{changeset: changeset}),
    do: Enum.any?([:told_at, :held], &Ash.Changeset.changing_attribute?(changeset, &1))

  def changed?(_notification), do: false
end
