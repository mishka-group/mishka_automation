# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowPage do
  @moduledoc """
  What One workflow (#56) needs of a `MishkaAutomation.Workflow` beyond the Workflows list.

  ## Its own settings

  How it runs, set on its Settings tab and kept on the workflow, not in a version, so a change
  holds at once without a publish:

    * `max_run_seconds`: how long a run may take. Empty or `0` (no limit) takes the site's
      Automation setting, and the workflow's own may only make it shorter: the site's caps it
      (`MishkaAutomation.Settings.Defaults.run_limit/2`, read when a run starts). The builder sets the same
      value beside the trigger: it rides in the draft it saves as `limits.max_run_seconds`, and
      `:save_draft` moves it here when it was changed there
      (`MishkaAutomation.Resources.Changes.SaveDraft`); a builder that is open follows a change made
      here at once;
    * `remind_after_minutes`: when the people who answer its cards are reminded, empty for the
      site's, `0` for never;
    * `card_wait_hours` and `card_then`: how long one of its cards waits (empty for the site's
      `automation.cards.ends_after`; a step's own `timeout_hours` wins over both), and what happens
      then;
    * `tell_owner`: how its owner hears about failures and held runs;
    * `max_parallel_runs`, `step_retries` and `keep_days`: runs at the same time, the tries of a
      step that is safe to repeat, and how long run records are kept;
    * `refused_before_skip`: how many times in a row a connection may be refused to its runs
      before its triggers' starts are skipped, empty for the site's
      (`MishkaAutomation.Resources.Fragments.WorkflowSkips`, ADR 0020);
    * `while_refused`: whether those starts are skipped or wait (#357, ADR 0065);
    * `starts_wait_most` and `starts_wait_hours`: how many of its triggers' starts may wait, and
      for how long, empty for the site's, which also caps them
      (`MishkaAutomation.Resources.Fragments.WorkflowStarts`);
    * `starter_permission`: the one more CMS permission whoever starts it needs, empty for none
      (`MishkaAutomation.Workflow.StarterPermission`, #10);
    * `run_mode`: durable or memory (ADR 0017, `MishkaAutomation.Memory`). Unlike the others it
      holds from the next publish, which writes it into the version (`limits.run_mode`), so a
      version keeps the mode it was published with; `live_mode` is the live version's. Memory
      is refused on a site a master has not turned it on for
      (`MishkaAutomation.Resources.Validations.MemoryOn`). It has this one home: a draft that
      carries a `limits.run_mode` never changes it, and the builder's Audit reads it here;
    * `memory_at_once`: the most of its memory runs in flight at once on a node, empty for the
      site's; read live from the trigger cache (`MishkaAutomation.Memory.Triggers`), so it holds
      from the next start, without a publish.

  `:update_settings` saves them with the name, the sentence of what it does and the owner
  (publisher). Moving it to another project stays `:move`, asked first on the page.

  ## Before it goes live

  `to_do` lists what it still needs (`MishkaAutomation.Workflow.ToDo`, with the items other
  extensions add on `"automation:workflow:to_do"`). A person publishes from its page with
  `:go_live`, refused while an item is open
  (`MishkaAutomation.Resources.Validations.ToDoDone`); `:publish` stays the unchecked way the
  builder and code use.

  ## A copy, and deleting it

  `:duplicate` makes a copy as a draft at level 1 (`MishkaAutomation.Resources.Changes.Duplicate`).
  `:destroy` works at once for a workflow that never ran, and for one with runs only once it has
  been archived for its site's wait, 90 days unless the site sets another on the Settings page;
  `:master_destroy` deletes an archived one at once, with its runs
  (`MishkaAutomation.Resources.Validations.MayDelete`).

  ## Its level history

  Making it and lowering its level emit `:level_changed` (`MishkaAutomation.Engine.Signals`), which
  `MishkaAutomation.LevelChange` keeps as its history.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @archived dgettext_noop(
              "errors",
              "It is archived, so it can't be changed. Bring it back first."
            )

  actions do
    update :update_settings do
      description "Keeps its name, its sentence, its owner and how it runs (#56, Settings)."
      require_atomic? false
      validate {TenantContext, require_master: false}

      accept [
        :name,
        :max_run_seconds,
        :remind_after_minutes,
        :card_wait_hours,
        :cards_in_chat,
        :tell_owner,
        :max_parallel_runs,
        :step_retries,
        :keep_days,
        :run_mode,
        :memory_at_once,
        :refused_before_skip,
        :while_refused,
        :starts_wait_most,
        :starts_wait_hours,
        :starter_permission
      ]

      argument :description, :string, constraints: [max_length: 200]

      argument :owner_id, :uuid do
        description "Who owns it from now on; they must hold a role in its project."
      end

      argument :answered_by, {:array, :uuid} do
        description "Who answers the cards of its steps that name nobody themselves, all of them; from the next publish."
        constraints max_length: 20
      end

      validate {MishkaAutomation.Resources.Validations.SitePeople,
                field: :answered_by, answer: true, held: &Changes.PutSettings.people/1}

      validate attribute_does_not_equal(:state, :archived), message: @archived
      validate one_of(:remind_after_minutes, [15, 30, 120, 0])
      validate one_of(:card_wait_hours, [1, 4, 24, 72])
      validate one_of(:max_parallel_runs, [1, 5, 20, 100])
      validate one_of(:step_retries, [0, 2, 5])
      validate one_of(:keep_days, [30, 90, 365])
      validate one_of(:refused_before_skip, [1, 3, 5, 10])
      validate one_of(:starts_wait_most, [100, 1_000, 5_000, 10_000, 50_000])
      validate one_of(:starts_wait_hours, [1, 4, 24, 72, 168])
      validate MishkaAutomation.Resources.Validations.MemoryOn
      validate MishkaAutomation.Resources.Validations.StarterPermissionHeld
      change Changes.PutSettings
      change Changes.PutOwner
    end

    update :master_update_settings do
      description "Keeps its name, its sentence, its owner and how it runs (#56, Settings), on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite

      accept [
        :name,
        :max_run_seconds,
        :remind_after_minutes,
        :card_wait_hours,
        :cards_in_chat,
        :tell_owner,
        :max_parallel_runs,
        :step_retries,
        :keep_days,
        :run_mode,
        :memory_at_once,
        :refused_before_skip,
        :while_refused,
        :starts_wait_most,
        :starts_wait_hours,
        :starter_permission
      ]

      argument :description, :string, constraints: [max_length: 200]

      argument :owner_id, :uuid do
        description "Who owns it from now on; they must hold a role in its project."
      end

      argument :answered_by, {:array, :uuid} do
        description "Who answers the cards of its steps that name nobody themselves, all of them; from the next publish."
        constraints max_length: 20
      end

      validate {MishkaAutomation.Resources.Validations.SitePeople,
                field: :answered_by, answer: true, held: &Changes.PutSettings.people/1}

      validate attribute_does_not_equal(:state, :archived), message: @archived
      validate one_of(:remind_after_minutes, [15, 30, 120, 0])
      validate one_of(:card_wait_hours, [1, 4, 24, 72])
      validate one_of(:max_parallel_runs, [1, 5, 20, 100])
      validate one_of(:step_retries, [0, 2, 5])
      validate one_of(:keep_days, [30, 90, 365])
      validate one_of(:refused_before_skip, [1, 3, 5, 10])
      validate one_of(:starts_wait_most, [100, 1_000, 5_000, 10_000, 50_000])
      validate one_of(:starts_wait_hours, [1, 4, 24, 72, 168])
      validate MishkaAutomation.Resources.Validations.MemoryOn
      validate MishkaAutomation.Resources.Validations.StarterPermissionHeld
      change Changes.PutSettings
      change Changes.PutOwner
    end

    update :go_live do
      description "Publishes it as a person does from its page: only once its to-do list is done."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :note, :string, constraints: [max_length: 500]
      argument :unchecked, :boolean, default: false
      argument :anyway, :string, constraints: [max_length: 500]
      argument :tell, :boolean, default: false
      validate MishkaAutomation.Resources.Validations.ToDoDone
      change {Changes.Publish, source: :draft}
      change Changes.CallersGoOn
    end

    update :master_go_live do
      description "Publishes it as a person does from its page: only once its to-do list is done, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :note, :string, constraints: [max_length: 500]
      argument :unchecked, :boolean, default: false
      argument :anyway, :string, constraints: [max_length: 500]
      argument :tell, :boolean, default: false
      validate MishkaAutomation.Resources.Validations.ToDoDone
      change {Changes.Publish, source: :draft}
      change Changes.CallersGoOn
    end

    create :duplicate do
      description "Makes a copy of a workflow as a draft at level 1: its steps, trigger and settings."
      argument :workflow_id, :uuid, allow_nil?: false
      validate {TenantContext, require_master: false}
      change Changes.Duplicate
      change relate_actor(:created_by, allow_nil?: true)

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: [by_id: actor(:id)]
    end

    create :master_duplicate do
      description "Makes a copy of a workflow of the site named as a draft at level 1: a master."
      accept [:site_id]
      argument :workflow_id, :uuid, allow_nil?: false
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.Duplicate
      change relate_actor(:created_by, allow_nil?: true)

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: [by_id: actor(:id)]
    end
  end

  policies do
    policy action([:duplicate, :master_duplicate]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor}
    end

    policy action([:update_settings, :master_update_settings, :go_live, :master_go_live]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher}
    end
  end

  calculations do
    calculate :owner_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :owner} do
      public? true
      description "Its owner's name as the reader may see it, a master's included."
    end

    calculate :paused_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :paused_by} do
      public? true
      description "Who paused it as the reader may see them, a master's included."
    end

    calculate :archived_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :archived_by} do
      public? true
      description "Who archived it as the reader may see them, a master's included."
    end

    calculate :to_do,
              {:array, :struct},
              MishkaAutomation.Resources.Calculations.ToDo do
      public? true
      constraints items: [instance_of: MishkaAutomation.Workflow.ToDo]
      description "What it still needs before it is published (`MishkaAutomation.Workflow.ToDo`)."
    end

    calculate :recent,
              :map,
              expr(
                fragment(
                  """
                  (SELECT jsonb_build_object(
                     'finished', count(*) FILTER (WHERE r.state IN ('succeeded', 'failed')),
                     'well', count(*) FILTER (WHERE r.state = 'succeeded' AND NOT r.warned),
                     'asked', count(*) FILTER (WHERE r.asked),
                     'usual_ms', round(percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM r.finished_at - r.inserted_at) * 1000)),
                     'slowest_ms', round(max(extract(epoch FROM r.finished_at - r.inserted_at) * 1000)))
                   FROM (SELECT state, asked, warned, inserted_at, finished_at FROM mishka_automation_runs
                         WHERE workflow_id = ? AND NOT sandbox ORDER BY inserted_at DESC LIMIT 20) AS r)
                  """,
                  id
                )
              ) do
      public? true

      description "Its last 20 runs outside the sandbox in numbers: `finished`, `well` (with no warning), `asked`, `usual_ms` and `slowest_ms` (nil before one finished)."
    end

    calculate :run_costs,
              :map,
              expr(
                fragment(
                  """
                  (SELECT jsonb_build_object(
                     'runs', count(*),
                     'spent', COALESCE(sum(c.spent), 0)::text,
                     'calls', COALESCE(sum(c.calls), 0),
                     'unpriced', COALESCE(sum(c.unpriced), 0))
                   FROM (SELECT id FROM mishka_automation_runs
                         WHERE workflow_id = ? AND state IN ('succeeded', 'failed') AND NOT sandbox
                         ORDER BY inserted_at DESC LIMIT 20) AS r
                   LEFT JOIN LATERAL (SELECT sum(u.cost) AS spent,
                                             count(*) FILTER (WHERE u.kind = 'model') AS calls,
                                             count(*) FILTER (WHERE u.cost_from IN ('none', 'partial')) AS unpriced
                                      FROM mishka_automation_usages AS u WHERE u.run_id = r.id) AS c ON true)
                  """,
                  id
                )
              ) do
      description "What its last 20 finished runs outside the sandbox cost, read from their usage rows: `runs`, `spent` (all of them, dollars as text), `calls` and `unpriced` (`MishkaAutomationWeb.Run.Costs.a_run/1` says it as the cost of one run)."
    end

    calculate :runs_by_day,
              {:array, :map},
              MishkaAutomation.Resources.Calculations.RunsByDay do
      public? true

      description "Its runs outside the sandbox on each of the last 14 days of its site, with the failed ones apart, in one grouped read."
    end

    calculate :step_numbers,
              :map,
              expr(
                fragment(
                  """
                  (WITH s AS (SELECT sr.id, sr.run_id, sr.state, sr.type, sr.outcome, sr.attempt, sr.run_ms
                              FROM mishka_automation_step_runs AS sr
                              JOIN mishka_automation_runs AS run ON run.id = sr.run_id
                              WHERE run.workflow_id = ? AND NOT run.sandbox AND sr.step_id = ?
                              ORDER BY sr.inserted_at DESC LIMIT 20)
                   SELECT jsonb_build_object(
                     'runs', count(*),
                     'finished', count(*) FILTER (WHERE s.state IN ('succeeded', 'failed')),
                     'ended', COALESCE(jsonb_agg(jsonb_build_object('type', s.type, 'outcome', s.outcome))
                                       FILTER (WHERE s.state = 'succeeded'), '[]'),
                     'again', count(*) FILTER (WHERE s.attempt > 1),
                     'usual_ms', round(percentile_cont(0.5) WITHIN GROUP (ORDER BY s.run_ms)),
                     'cost_share', (SELECT round(100 * COALESCE(sum(u.cost) FILTER (WHERE u.step_run_id IN (SELECT id FROM s)), 0)
                                                 / NULLIF(sum(u.cost), 0))
                                    FROM mishka_automation_usages AS u
                                    WHERE u.run_id IN (SELECT run_id FROM s)),
                     'unpriced', (SELECT count(*) FROM mishka_automation_usages AS u
                                  WHERE u.step_run_id IN (SELECT id FROM s) AND u.cost_from IN ('none', 'partial')))
                   FROM s)
                  """,
                  id,
                  ^arg(:step_id)
                )
              ) do
      public? true
      argument :step_id, :string, allow_nil?: false

      description "One of its steps over its last 20 records outside the sandbox: `runs`, `finished`, `ended` (the type and outcome of each that ended by itself, which `MishkaAutomation.StepType.fell_short?/2` reads), `again`, `usual_ms`, `cost_share`, the percent of what the runs of those records cost that it cost (nil when they cost nothing), and `unpriced`, its calls no full price is known for."
    end
  end

  aggregates do
    exists :tried_in_sandbox, :runs do
      public? true
      filter expr(sandbox == true)
      multitenancy :bypass
      authorize? false
      description "Whether a sandbox run of it ever started."
    end
  end

  attributes do
    attribute :memory_at_once, :integer do
      public? true
      constraints min: 1, max: 100_000

      description "The most of its memory runs in flight at once on a node; empty for the site's (`automation.memory.at_once`), which also holds it (#142)."
    end

    attribute :run_mode, :atom do
      allow_nil? false
      default :durable
      public? true
      constraints one_of: [:durable, :memory]

      description "How its next published version runs: `:durable` (a journal of rows and jobs) or `:memory` (one task, no rows, lost if the server stops; ADR 0017)."
    end

    attribute :live_mode, :atom do
      allow_nil? false
      default :durable
      public? true
      constraints one_of: [:durable, :memory]

      description "How its live version runs: the run mode it was published with."
    end

    attribute :max_run_seconds, :integer do
      public? true
      constraints min: 0, max: 2_592_000

      description "How long a run may take, never longer than the site's; empty or `0` takes the site's."
    end

    attribute :remind_after_minutes, :integer do
      public? true
      constraints min: 0, max: 10_080

      description "When the people who answer its cards are reminded; empty for the site's, `0` never."
    end

    attribute :card_wait_hours, :integer do
      public? true
      constraints min: 1, max: 720

      description "How long one of its cards waits for an answer, unless its step says; empty for the site's."
    end

    attribute :cards_in_chat, :boolean do
      allow_nil? false
      public? true
      default true

      description "Whether the people its cards ask get them in their own chat too, where the site sends cards there."
    end

    attribute :card_then, :atom do
      allow_nil? false
      public? true
      default :stop
      constraints one_of: [:stop, :next, :owner]
      description "When a card waited its time: stop the run, ask the next person, or the owner."
    end

    attribute :tell_owner, :atom do
      allow_nil? false
      public? true
      default :admin
      constraints one_of: [:admin, :email, :chat]
      description "How its owner hears about failures and held runs."
    end

    attribute :max_parallel_runs, :integer do
      allow_nil? false
      public? true
      default 5
      constraints min: 1, max: 100

      description "Its runs at the same time; more runs, by a trigger or by hand, wait their turn."
    end

    attribute :step_retries, :integer do
      allow_nil? false
      public? true
      default 2
      constraints min: 0, max: 5
      description "How many more times a failed step that is safe to repeat is tried."
    end

    attribute :keep_days, :integer do
      allow_nil? false
      public? true
      default 90
      constraints min: 1, max: 365
      description "How long the records of its runs are kept."
    end

    attribute :starter_permission, :string do
      public? true
      constraints max_length: 200

      description "The one more CMS permission whoever starts it needs, beside the role in its project; empty for none."
    end
  end
end
