# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LogExport do
  @moduledoc """
  A file of the Control room's log (#79, "Export the log"), for a person's own log tools. The form
  (gervaz, `:export_log`) offers:

    * **What the file holds** (`holds`): `:runs`, the lines of runs, or `:receipts`, the agent
      receipts the log shows beside them (`MishkaAutomation.Receipts.LogFile`). Offered to a person
      who may read receipts; one who may not has nothing to export of them;
    * **Which events** (`range`): `:filters`, what the log's filters show now (the window's start
      `since`, `source`, the words `q`, `by`, one site of All sites `event_site_id`, and the box or
      run whose lines it shows: `run_id`, `workflow_id`, `project_id`, `started_by`; of receipts also `receipt_id`, `op`,
      `rstatus`, `rsource` and `rnode`), or every line
      of `:hour` (the last hour) or `:day` (the last 24 hours), whatever the filters say;
    * **Format** (`format`): `:jsonl` (JSON lines), `:csv` or `:otel` (OpenTelemetry's OTLP JSON
      logs, with the run's trace id and a span id for each line, so a trace opens in another tool);
    * **Levels** (`levels`): the levels it holds, at least one ("Pick at least one level.");
    * **Leave out prompt text and answers** (`leave_out_text`, on by default): the file holds only
      names, numbers and ids, never a line's message.

  `:make` keeps the request as the person reads the log (`MishkaAutomation.Run.LogFile`): it
  closes the window (`until`, now), counts the lines it will hold (one query) and is refused with
  "There is nothing to export." when there is none, so no row is kept. Then its `:build` job
  (AshOban, queue `automation`) writes the file as its maker (read again with their permissions,
  `MishkaAutomation.Engine.Actor`, a master as the admin of the export's site when it has one),
  500 lines at a time, and tells them in the bell, "The log is exported", with its link.

  The maker's page follows `MishkaAutomation.Topics.log_export/1`: `"progress"` after each 500
  lines, then `"build"` (`state` `:ready`, or `:failed` when no line is left) or `"fail"` (the job
  failed for good). Neither carries the file.

  The file holds what its maker reads in the log: a site user's site, a master's picked site, or
  every site for a master on All sites (`site_id` nil), each line with its site's name then. A
  site user asks only in their own site.

  A file is kept 7 days: every hour the `:sweep` trigger deletes the ones that are older. Only the
  person who asked reads it, a master included (the core's `MishkaCmsCoreWeb.DownloadController`
  serves it, `MishkaAutomation.Run.LogFile.file/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_log_export, :made]` once a file is written, with the measurements
      `:lines` and `:bytes`, and the metadata `:site_id` and `:format`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [MishkaAutomation.Resources.Fragments.PersonalFile],
    extensions: [AshOban, MishkaGervaz.Resource],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  import MishkaAutomationWeb.NextGervaz, only: [only_opens: 0]

  @levels [:debug, :info, :warn, :error]

  postgres do
    table "mishka_automation_log_exports"
    repo Application.compile_env!(:mishka_cms_core, :repo)
    migration_defaults levels: ~S|["info", "warn", "error"]|

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :delete
    end

    custom_indexes do
      index [:site_id], where: "site_id IS NOT NULL", all_tenants?: true
      index [:user_id], all_tenants?: true
      index [:expires_at], all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :build do
        action :build
        read_action :engine_read
        where expr(state == :making)
        queue(:automation)
        worker_priority(2)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :fail
        actor_persister(MishkaAutomation.Engine.Actor)
        worker_module_name(MishkaAutomation.Engine.Workers.BuildLogExport)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.BuildLogExport)
      end

      trigger :sweep do
        action :sweep
        read_action :engine_read
        where expr(expires_at < now())
        queue(:automation)
        worker_priority(3)
        scheduler_cron("29 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.SweepLogExport)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.SweepLogExport)
      end
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :export_log
      end

      source do
        actions do
          create :make
          update :build
          read :read
        end
      end

      groups do
        group :file do
          fields [:holds, :range, :format, :levels, :leave_out_text]
        end
      end

      fields do
        field :holds, :segmented do
          default "runs"
          options &MishkaAutomation.LogExport.holds_options/0
          visible &MishkaAutomation.LogExport.offers_receipts?/1
          only_opens()

          ui do
            label fn -> dgettext("mishka_gervaz", "What the file holds") end
          end
        end

        field :range, :choice_cards do
          default "filters"
          options &MishkaAutomation.LogExport.range_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Which events") end
          end
        end

        field :format, :segmented do
          default "jsonl"
          options &MishkaAutomation.LogExport.format_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Format") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "OpenTelemetry keeps the trace and span ids, so a trace opens in your own tool."
              )
            end
          end
        end

        field :levels, :multi_select do
          options &MishkaAutomation.LogExport.level_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Levels") end
          end
        end

        field :leave_out_text, :toggle do
          default true

          ui do
            label fn -> dgettext("mishka_gervaz", "Leave out prompt text and answers") end
            note fn -> dgettext("mishka_gervaz", "Only names, numbers and ids are written.") end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Make the file") end
          loading_label fn -> dgettext("mishka_gervaz", "Writing the file…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The triggers' read: every site's files when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :make do
      description "Asks for a file of the log as the person reads it; its `:build` job writes it."
      primary? true

      accept [
        :holds,
        :range,
        :format,
        :levels,
        :leave_out_text,
        :since,
        :source,
        :q,
        :by,
        :event_site_id,
        :run_id,
        :workflow_id,
        :project_id,
        :started_by,
        :receipt_id,
        :op,
        :rstatus,
        :rsource,
        :rnode
      ]

      validate attribute_does_not_equal(:levels, []),
        message: dgettext_noop("mishka_gervaz", "Pick at least one level.")

      change relate_actor(:user)
      change set_attribute(:expires_at, &MishkaAutomation.Run.LogFile.expires_at/0)
      change MishkaAutomation.Resources.Changes.MakeLogExport
    end

    update :build do
      description "The background job writes the file as its maker and tells them."
      require_atomic? false
      transaction? false
      change MishkaAutomation.Resources.Changes.MakeLogExport
    end

    update :fail do
      description "The background job failed for good."
      require_atomic? false
      change set_attribute(:state, :failed)
    end

    destroy :sweep do
      description "A file older than 7 days is deleted."
      require_atomic? false
    end
  end

  policies do
    policy action(:make) do
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: [
                      "admin:dashboard:automation:run",
                      "admin:api:automation:run",
                      "admin:dashboard:automation:workflow",
                      "admin:api:automation:workflow"
                    ]}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:log_export"

    publish :build, [:id], transform: &MishkaAutomation.LogExport.ended/1
    publish :fail, [:id], transform: &MishkaAutomation.LogExport.ended/1
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :holds, :atom do
      allow_nil? false
      public? true
      default :runs
      constraints one_of: [:runs, :receipts]
      description "The lines of runs, or the agent receipts."
    end

    attribute :range, :atom do
      allow_nil? false
      public? true
      default :filters
      constraints one_of: [:filters, :hour, :day]

      description "Which lines: what the log's filters show, or every line of the last hour or day."
    end

    attribute :format, :atom do
      allow_nil? false
      public? true
      default :jsonl
      constraints one_of: [:jsonl, :csv, :otel]
      description "JSON lines, CSV, or OpenTelemetry's OTLP JSON logs."
    end

    attribute :levels, {:array, :atom} do
      allow_nil? false
      public? true
      default [:info, :warn, :error]
      constraints items: [one_of: @levels], max_length: 4
      description "The levels the file holds."
    end

    attribute :leave_out_text, :boolean do
      allow_nil? false
      public? true
      default true
      description "Leaves every line's message out: only names, numbers and ids are written."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :making
      constraints one_of: [:making, :ready, :failed]
    end

    attribute :since, :utc_datetime_usec do
      public? true
      description "The start of the log's window: only the lines since then."
    end

    attribute :until, :utc_datetime_usec do
      public? true
      description "The end of the window: when it was asked for, so a later line is never in it."
    end

    attribute :source, :string do
      public? true
      constraints max_length: 120
      description "The sources the file keeps, their words joined by commas; nil: every source."
    end

    attribute :q, :string do
      public? true
      constraints max_length: 120
      description "The words the lines were found by."
    end

    attribute :by, :string do
      public? true
      constraints max_length: 10
      description "`engine` or `person`: who did it; nil: anyone."
    end

    attribute :event_site_id, :uuid do
      public? true
      description "One site of a master's All sites; nil: every site the reader reads."
    end

    attribute :run_id, :uuid, public?: true, description: "Only this run's lines."
    attribute :workflow_id, :uuid, public?: true, description: "Only this workflow's lines."
    attribute :project_id, :uuid, public?: true, description: "Only this project's lines."

    attribute :started_by, :string do
      public? true
      constraints max_length: 20
      description "Only the lines of runs started this way (a run's `started_by_kind`)."
    end

    attribute :receipt_id, :string do
      public? true
      constraints max_length: 60
      description "Only this receipt."
    end

    attribute :op, :string do
      public? true
      constraints max_length: 200
      description "Only the receipts of this operation."
    end

    attribute :rstatus, :string do
      public? true
      constraints max_length: 20
      description "Only the receipts with this status."
    end

    attribute :rsource, :string do
      public? true
      constraints max_length: 20
      description "Only the receipts somebody of this kind asked for."
    end

    attribute :rnode, :string do
      public? true
      constraints max_length: 200
      description "Only the receipts of this node."
    end

    attribute :count, :integer do
      public? true
      description "How many lines the file holds: counted when asked, written by its job."
    end

    attribute :body, :binary, description: "The file."
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false, public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  @doc "The two things a file may hold, for its form."
  @spec holds_options() :: [{String.t(), String.t()}]
  def holds_options do
    [
      {dgettext("mishka_gervaz", "Lines of runs"), "runs"},
      {dgettext("mishka_gervaz", "Agent receipts"), "receipts"}
    ]
  end

  @doc "Whether the form offers receipts: its page says so for a person who may read them."
  @spec offers_receipts?(map()) :: boolean()
  def offers_receipts?(%{defaults: %{reads_receipts?: reads?}}), do: reads?
  def offers_receipts?(_state), do: false

  @doc """
  The three cards of "Which events". What the filters show names how many the file will hold of
  what the form holds now, the `shown` or the `receipts` the page passes in the form's defaults.
  """
  @spec range_options(map()) :: [keyword()]
  def range_options(state) do
    holds = MishkaAutomationWeb.FormState.value(state, :holds, "runs")

    [
      [
        label: dgettext("mishka_gervaz", "What the filters show"),
        value: "filters",
        description: now_text(holds, Map.get(state, :defaults))
      ],
      [
        label: dgettext("mishka_gervaz", "The last hour"),
        value: "hour",
        description: every_text(holds)
      ],
      [
        label: dgettext("mishka_gervaz", "The last 24 hours"),
        value: "day",
        description: every_text(holds)
      ]
    ]
  end

  defp now_text("receipts", %{receipts: count}) when is_integer(count),
    do:
      dgettext(
        "mishka_gervaz",
        ".input {$count :number}\n.match $count\none {{1 receipt now}}\n* {{{$count} receipts now}}",
        count: count
      )

  defp now_text(_runs, %{shown: count}) when is_integer(count),
    do:
      dgettext(
        "mishka_gervaz",
        ".input {$count :number}\n.match $count\none {{1 event now}}\n* {{{$count} events now}}",
        count: count
      )

  defp now_text(_holds, _no_count), do: nil

  defp every_text("receipts"),
    do: dgettext("mishka_gervaz", "Every receipt, whatever the filters say")

  defp every_text(_runs),
    do: dgettext("mishka_gervaz", "Every event, whatever the filters say")

  @doc "The three formats of the file, for its form."
  @spec format_options() :: [{String.t(), String.t()}]
  def format_options do
    [
      {dgettext("mishka_gervaz", "JSON lines"), "jsonl"},
      {dgettext("mishka_gervaz", "CSV"), "csv"},
      {dgettext("mishka_gervaz", "OpenTelemetry"), "otel"}
    ]
  end

  @doc "The four levels a file may hold, for its form."
  @spec level_options() :: [{String.t(), String.t()}]
  def level_options do
    [
      {dgettext("mishka_gervaz", "Debug"), "debug"},
      {dgettext("mishka_gervaz", "Info"), "info"},
      {dgettext("mishka_gervaz", "Warn"), "warn"},
      {dgettext("mishka_gervaz", "Error"), "error"}
    ]
  end

  @doc false
  def ended(%{data: export}), do: Map.take(export, [:id, :state, :count, :format, :holds])
end
