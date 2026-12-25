# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunEvent do
  @moduledoc """
  One line of a run's journal, or of one step's log (#57: "rows, not a text blob"). A journal line
  has no `step_run_id` ("The run started.", "A card was sent. The run is parked."); a log line
  belongs to one `MishkaAutomation.StepRun` (one attempt at one visit).

  `seq` rises with every line of every run (a `bigserial`), so a run's lines in `seq` order are the
  order they were written, and a page that reconnects reads only the lines after the last one it
  holds (`:after_seq`). `kind` says what the line is (`"run_started"`, `"step_done"`,
  `"wait_opened"`, `"log"`, ...; an extension's starts with its name and a dot), `message` is the
  sentence the page shows and `meta` what else it keeps (never a secret).

  A line with no `run` tells what happens on a site outside every run: a connection refused, a level a
  workflow lost by itself, a budget held, a coding agent's task (`MishkaAutomation.Run.SiteLines`,
  `MishkaAutomation.Engine.Journal.outside/3`). It may name what it is `about`, a workflow or a project,
  whose members read it; one that names neither is for who holds all of Automation.

  Only the engine writes, through `MishkaAutomation.Engine.Journal.write/3`: the `:write` action passes
  its policy only in AshOban's private context, as the engine's other writes do. Reading follows
  the run's project role (`MishkaAutomation.Resources.Fragments.RunRecordPolicies`).

  Every line is broadcast on `automation:run_event:<run_id>` (`MishkaAutomation.Topics`), so the
  One run page grows its log and its journal without a reload, and on
  `automation:run_event:<site_id>:created`, so the Control room's log grows as its site's runs
  write (`MishkaAutomation.Resources.Fragments.RunEventLog`).

  A step's line that the journal also tells (`journal_kinds/0`: started, done, failed, tried
  again, a card sent, waiting for its time, another run or room in a budget, a group opened or
  joined, a line a step asked to write) or a model's answer (`model_*`) is written once, with its step run: the step's log and the
  run's journal both read it.

  A run's start and end (`MishkaAutomation.Activity.kinds/0`) are entries of the core's activity log
  too (`MishkaAutomation.Activity`), read newest first through two partial indexes on `at`: one per
  site, one over every site for a master.

  A line written with a `key` is written once per run: a job that runs again (a retry after a
  crash) writes the same line with the same key, and the second write adds nothing (identity
  `:one_per_key`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub, MishkaAutomation.Resources.Notifiers.TellActivity],
    fragments: [
      MishkaAutomation.Resources.Fragments.JournalTrim,
      MishkaAutomation.Resources.Fragments.RunRecordPolicies,
      MishkaAutomation.Resources.Fragments.RunEventLog
    ]

  @journal_kinds [
    "step_started",
    "step_done",
    "step_retried",
    "step_failed",
    "step_late",
    "step_kept",
    "step_waiting",
    "wait_opened",
    "card_answered",
    "gate_opened",
    "gate_closed",
    "log_debug",
    "log_info",
    "log_warn",
    "log_error",
    "check_info",
    "check_warn"
  ]

  @doc """
  The kinds of a step's line that the run's journal lists too, beside every model call's
  (`model_*`), tool call's (`tool_*`) and coding session's (`agent_*`), see `journal?/1`.
  """
  @spec journal_kinds() :: [String.t()]
  def journal_kinds, do: @journal_kinds

  @doc "Whether the run's journal lists `line`, as `:journal` reads them."
  @spec journal?(map()) :: boolean()
  def journal?(%{step_run_id: nil}), do: true
  def journal?(%{kind: "model_" <> _call}), do: true
  def journal?(%{kind: "tool_" <> _call}), do: true
  def journal?(%{kind: "agent_" <> _session}), do: true
  def journal?(%{kind: kind}), do: kind in @journal_kinds

  postgres do
    table "mishka_automation_run_events"
    repo Application.compile_env!(:mishka_cms_core, :repo)
    migration_types seq: :bigserial

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :step_run, on_delete: :delete
      reference :about_workflow, on_delete: :delete
      reference :about_project, on_delete: :delete
    end

    custom_indexes do
      index [:run_id], all_tenants?: true
      index [:step_run_id], where: "step_run_id IS NOT NULL", all_tenants?: true
      index [:about_workflow_id], where: "about_workflow_id IS NOT NULL", all_tenants?: true
      index [:about_project_id], where: "about_project_id IS NOT NULL", all_tenants?: true
      index [:run_id, :seq]
      index [:step_run_id, :seq]
      index [:site_id, :at]

      index [:at],
        name: "mishka_automation_run_events_site_activity_index",
        where: "kind IN ('run_started', 'run_finished', 'run_failed', 'run_cancelled')"

      index [:at],
        name: "mishka_automation_run_events_activity_index",
        where: "kind IN ('run_started', 'run_finished', 'run_failed', 'run_cancelled')",
        all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :write do
      description "The engine writes one line of a run's journal, of a step's log or of a site outside its runs."

      accept [
        :run_id,
        :step_run_id,
        :about_workflow_id,
        :about_project_id,
        :kind,
        :message,
        :meta,
        :key,
        :at
      ]
    end

    read :journal do
      description "A run's journal: its lines that belong to no step and the step lines it tells (`journal_kinds/0`), oldest first."
      argument :run_id, :uuid, allow_nil?: false

      filter expr(
               run_id == ^arg(:run_id) and
                 (is_nil(step_run_id) or kind in ^@journal_kinds or
                    string_starts_with(kind, "model_") or string_starts_with(kind, "tool_") or
                    string_starts_with(kind, "agent_"))
             )

      prepare build(sort: [seq: :asc])
      pagination keyset?: true, required?: false
    end

    read :of_step do
      description "One step run's log, oldest first."
      argument :step_run_id, :uuid, allow_nil?: false
      filter expr(step_run_id == ^arg(:step_run_id))
      prepare build(sort: [seq: :asc])
      pagination keyset?: true, required?: false
    end

    read :of_step_runs do
      description "The log of a step over all its step runs (its tries, and what it did before and after a wait), in the order written."
      argument :step_run_ids, {:array, :uuid}, allow_nil?: false
      filter expr(step_run_id in ^arg(:step_run_ids))
      prepare build(sort: [seq: :asc])
      pagination keyset?: true, required?: false
    end

    read :after_seq do
      description "Every line of a run written after `seq`: what a page that reconnects has not read."
      argument :run_id, :uuid, allow_nil?: false
      argument :seq, :integer, allow_nil?: false, constraints: [min: 0]
      filter expr(run_id == ^arg(:run_id) and seq > ^arg(:seq))
      prepare build(sort: [seq: :asc])
      pagination keyset?: true, required?: false
    end
  end

  policies do
    bypass [action(:write), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(:write) do
      forbid_if always()
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:run_event"
    publish_all :create, [:run_id]
    publish_all :create, [:site_id, "created"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    integer_primary_key :seq, public?: true

    attribute :kind, :string do
      allow_nil? false
      public? true
      constraints max_length: 80, match: ~r/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)?$/
    end

    attribute :message, :string, allow_nil?: false, public?: true, constraints: [max_length: 2000]
    attribute :meta, :map, allow_nil?: false, default: %{}, public?: true

    attribute :key, :string do
      public? true
      constraints max_length: 300

      description "What makes the line one of its kind in its run; nil for a line that may repeat."
    end

    create_timestamp :at do
      public? true
      writable? true
      description "When it happened: a model call's line keeps when the model answered."
    end
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :run, MishkaAutomation.Run do
      public? true
      description "The run it is a line of; nil for a line of the site outside every run."
    end

    belongs_to :step_run, MishkaAutomation.StepRun, public?: true

    belongs_to :about_workflow, MishkaAutomation.Workflow do
      public? true
      description "The workflow a line outside every run is about."
    end

    belongs_to :about_project, MishkaAutomation.Project do
      public? true
      description "The project a line outside every run is about, when no workflow is named."
    end
  end

  identities do
    identity :one_per_key, [:run_id, :key]
  end
end
