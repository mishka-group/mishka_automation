# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CodingTask do
  @moduledoc """
  One piece of work for a coding agent of a site (#40, #70, ADR 0059): an issue to solve on its own
  branch, a workflow's step that waits for an agent, or one try of a case on Evals (`kind`). Agents take tasks through the
  hub's `tasks.*` tools (`MishkaAutomation.Coding.Tasks.Agent`); a person makes, gives, stops and
  restarts them.

  ## Its life

  | `state` | When |
  |---|---|
  | `:ready` | nobody has it: any machine it fits may take it, or only the one it names (`machine_id`), and none that gave it back (`given_back_by`) |
  | `:claimed` | one machine has it, and nothing was said yet |
  | `:planning`, `:writing` | its agent works |
  | `:checking` | the work was handed in, and the site checks it |
  | `:waiting` | a person was asked, and it waits for the answer |
  | `:opening` | it was approved, and its pull request is opened |
  | `:done`, `:failed`, `:stopped` | it is over, and says why |

  Only one machine holds a task. Its claim ends when its agent says nothing for
  #{30} minutes (`:quiet`), and the task is ready again on the same branch. A person's answer is not
  waited for by a clock: a task that is `:waiting` keeps its machine.

  `attempt` counts the claims, `stage` the six steps of the page, and `line_count` numbers its
  log (`MishkaAutomation.CodingLine`): an action that says something to the log writes the line
  itself (`MishkaAutomation.Coding.Tasks.Log`).

  The site names the branch when the task is made (`MishkaAutomation.Coding.Tasks.Branch`), so no
  agent chooses where it pushes. An `outside` task goes only to a machine with a strict sandbox
  (`MishkaAutomation.Coding.Box`).

  ## What goes in and comes out

  A task may have no repository: something to write, to look up or to turn into a file. It has no branch
  and nothing to check, so it is done when its agent hands it in. The task of a workflow's step that has a
  repository is done when its checks passed: the steps after it go on. The try of a case on Evals ends there
  too, and its branch is pushed nowhere (`MishkaAutomation.Coding.Eval.Work`). Any task may carry `input`, the named
  values it works with, and `output_shape`, a `MishkaAutomation.Schema` its answer must fit. What an
  agent hands in is always `MishkaAutomation.Coding.HandIn`: its `answer`, its `output` and, with no
  repository, its `files` (`MishkaAutomation.CodingFile`).

  `skills` are the rules of the site's Library its agent follows, by the version each was made with
  (`MishkaAutomation.Coding.Tasks.Skills`). `lessons` are what people said of earlier work and somebody approved,
  by the version each was made with too (`MishkaAutomation.Coding.Tasks.Lessons`).

  ## What it teaches

  A task that is done after a fix round on a repository is looked at once (`:teach`, `taught_at`): a check that failed
  in one round and passed in a later one may become a lesson of its repository, which waits for a person
  (`MishkaAutomation.Coding.Tasks.Repairs`).

  ## Who

  `automation:agents` reads the tasks of a site, `automation:agents:write` makes and changes them. What
  has an agent or a machine work or sends its work out (`:add`, `:give`, `:again`, `:check_again`, `:push_again`)
  also asks for a role in its project that holds `run`, as a run of a workflow there does; a holder of all of
  Automation needs none. A master works on any site. What an agent does goes through `MishkaAutomation.Coding.Tasks` alone:
  no person runs those actions.

  ## Keeping

  A task that is over goes with its lines and messages once it is older than the site keeps its
  journal (`MishkaAutomation.Settings.SiteLimits.journal_days/1`), every night at 03:51.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban, GuardedStruct.AshResource],
    fragments: [MishkaAutomation.Resources.Fragments.CodingTaskAdmin]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding

  alias MishkaAutomation.Coding.Tasks.{
    Branch,
    ForMachine,
    LetGo,
    Log,
    PickLessons,
    PickSkills,
    Repairs,
    Shape,
    Trim,
    Vouch
  }

  alias MishkaAutomation.CodingMachine
  alias MishkaAutomation.Resources.Calculations.PersonText
  alias MishkaAutomation.Resources.Changes.TellLog
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{TenantContext, TenantIsolation}

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @working [:claimed, :planning, :writing]
  @held @working ++ [:checking, :waiting, :opening]
  @ended [:done, :failed, :stopped]
  @stages [:reproduce, :fix, :checks, :evidence, :review, :pull_request]
  @quiet_minutes 30
  @given [
    :project_id,
    :connection_id,
    :repository,
    :source,
    :number,
    :title,
    :body,
    :base,
    :agent,
    :runs_on,
    :machine_id,
    :level,
    :outside,
    :rounds,
    :budget,
    :checks,
    :check_options,
    :input,
    :output_shape
  ]
  @skill_names "The skills of the Library its agent follows, by name; it keeps the version that is live now."
  @agents_own [:claim, :progress, :ask, :answered, :hear, :hand_in, :wrong, :let_go, :give_back]
  @runners_own [:sent, :told, :push_told]
  @checks_own [:start_from, :warn, :check, :judge]
  @steps_own [
    :for_step,
    :for_eval,
    :next_round,
    :holding_skill,
    :drop,
    :given,
    :tell_step,
    :look_again,
    :done_of_run,
    :run_stopped,
    :teach
  ]
  @openings_own [:open, :opened, :not_opened, :refuse]
  @system @agents_own ++
            @runners_own ++
            @checks_own ++ @steps_own ++ @openings_own ++ [:quiet, :trim, :trimmed, :engine_read]

  postgres do
    table "mishka_automation_coding_tasks"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :project, on_delete: :delete
      reference :machine, on_delete: :nilify
      reference :connection, on_delete: :nilify
      reference :made_by, on_delete: :nilify
      reference :stopped_by, on_delete: :nilify
      reference :vouched_machine, on_delete: :nilify
      reference :vouched_by, on_delete: :nilify
      reference :run, on_delete: :nilify
    end

    custom_indexes do
      index [:state, :id]
      index [:project_id], all_tenants?: true
      index [:machine_id], where: "machine_id IS NOT NULL", all_tenants?: true
      index [:connection_id], where: "connection_id IS NOT NULL", all_tenants?: true
      index [:made_by_id], where: "made_by_id IS NOT NULL", all_tenants?: true
      index [:stopped_by_id], where: "stopped_by_id IS NOT NULL", all_tenants?: true
      index [:vouched_machine_id], where: "vouched_machine_id IS NOT NULL", all_tenants?: true
      index [:vouched_by_id], where: "vouched_by_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true

      # the tasks that are over and whose step has not read it
      index [:ended_at],
        name: "mishka_automation_coding_tasks_untold_index",
        where: "kind = 'step' AND ended_at IS NOT NULL AND given_at IS NULL",
        all_tenants?: true

      # the tasks that were repaired and may teach something
      index [:ended_at],
        name: "mishka_automation_coding_tasks_untaught_index",
        where:
          "state = 'done' AND fix_round > 0 AND repository_key IS NOT NULL AND taught_at IS NULL",
        all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :quiet do
        action :quiet
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state in ^@working and last_call_at < ago(^@quiet_minutes, :minute))
        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.CodingTask.Workers.Quiet)
        scheduler_module_name(MishkaAutomation.CodingTask.Schedulers.Quiet)
      end

      trigger :look_again do
        action :look_again
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(kind == :step and state == :ready)
        queue(:automation)
        scheduler_cron(false)
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.CodingTask.Workers.LookAgain)
      end

      trigger :tell_step do
        action :tell_step
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(kind == :step and ended_at > ago(1, :day) and is_nil(given_at))
        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.CodingTask.Workers.TellStep)
        scheduler_module_name(MishkaAutomation.CodingTask.Schedulers.TellStep)
      end

      # Apart from the engine's work, as it asks a model. Asked once: a lesson is worth no second question.
      trigger :teach do
        action :teach
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                state == :done and fix_round > 0 and not is_nil(repository_key) and
                  is_nil(taught_at) and ended_at > ago(1, :day) and kind != :eval and
                  (is_nil(run_id) or not run.sandbox)
              )

        queue(:knowledge_eval)
        scheduler_queue(:automation)
        worker_priority(5)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(1)
        timeout &MishkaAutomation.Engine.Limits.job_timeout/1
        worker_module_name(MishkaAutomation.CodingTask.Workers.Teach)
        scheduler_module_name(MishkaAutomation.CodingTask.Schedulers.Teach)
      end
    end

    scheduled_actions do
      schedule :trim, "51 3 * * *" do
        action :trim
        queue(:automation)
        priority 3
        list_tenants(MishkaAutomation.Resources.Actions.TrimJournal)
        worker_module_name(MishkaAutomation.CodingTask.Workers.Trim)
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :title, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=200)"

    field :body, :string, derives: "sanitize(trim) validate(optional=[string, max_len=50000])"

    field :stopped_why, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=300])"

    sub_field :skills, list(struct()), structs: true do
      field :slug, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=40)"
      field :title, String.t(), enforce: true, derives: "validate(string, not_empty)"
      field :version, integer(), enforce: true, derives: "validate(integer, min_len=1)"
      field :version_id, String.t(), derives: "validate(optional=[uuid])"
    end

    sub_field :lessons, list(struct()), structs: true do
      field :note_id, String.t(), enforce: true, derives: "validate(uuid)"
      field :version, integer(), enforce: true, derives: "validate(integer, min_len=1)"

      field :reach, atom(),
        enforce: true,
        derives: "validate(enum=Atom[step::workflow::repository::project::site])"
    end
  end

  actions do
    read :read do
      description "The coding tasks of one site."
      primary? true
      pagination offset?: true, keyset?: true, required?: false, countable: true
    end

    read :master_list do
      description "The coding tasks of every site: a master on All sites."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
    end

    read :master_get do
      description "One coding task of any site by id: a master's page."
      get? true
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
    end

    read :engine_read do
      description "The triggers' read: every site's tasks when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :add do
      description "Makes a task of the person's own site, ready for an agent, and names its branch."
      primary? true
      accept @given

      argument :skill_names, {:array, :string} do
        default []
        constraints max_length: 20, items: [max_length: 40]
        description @skill_names
      end

      validate {TenantContext, require_master: false}
      validate present(:project_id)
      validate Shape
      validate {TenantIsolation, field: :project_id, resource: MishkaAutomation.Project}
      validate ForMachine

      validate {TenantIsolation,
                field: :connection_id, resource: MishkaAutomation.Connection, optional: true}

      change relate_actor(:made_by, allow_nil?: true)
      change PickSkills
      change PickLessons
      change Branch
    end

    create :master_add do
      description "Makes a task of the site a master picks, ready for an agent, and names its branch."
      accept [:site_id | @given]

      argument :skill_names, {:array, :string} do
        default []
        constraints max_length: 20, items: [max_length: 40]
        description @skill_names
      end

      validate present([:site_id, :project_id])
      validate Shape
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {TenantIsolation, field: :project_id, resource: MishkaAutomation.Project}
      validate ForMachine

      validate {TenantIsolation,
                field: :connection_id, resource: MishkaAutomation.Connection, optional: true}

      change relate_actor(:made_by, allow_nil?: true)
      change PickSkills
      change PickLessons
      change Branch
    end

    update :free do
      description "Takes a task from the machine that has it: it is ready for any other, on the same branch. Not one whose pull request is opened: its work is done."
      primary? true
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change filter(expr(state in ^@held and state != :opening))
      change set_attribute(:only_machine_id, nil)
      change set_attribute(:given_back_why, nil)
      change set_attribute(:given_back_by, [])
      change {Log, tag: :ready, say: :freed}
      change LetGo
      change run_oban_trigger(:look_again), where: attribute_equals(:kind, :step)
    end

    update :give do
      description "Keeps a task that nobody has for one agent, and for one machine of it when it is named: that agent takes it at its next call."
      require_atomic? false
      accept [:agent, :machine_id]
      validate {TenantContext, require_master: false}
      validate present([:agent, :machine_id], at_least: 1)
      validate {ForMachine, vouches: true}
      change filter(expr(state == :ready))
      change set_attribute(:only_machine_id, nil)
      change Vouch
      change set_attribute(:given_back_why, nil)
      change set_attribute(:given_back_by, [])
      change {Log, tag: :ready, say: :given}
      change run_oban_trigger(:look_again), where: attribute_equals(:kind, :step)
    end

    update :stop do
      description "Stops a task, with a reason. Its agent hears it at its next call; the branch and the log stay."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 300]
      validate {TenantContext, require_master: false}
      change filter(expr(state not in ^@ended))
      change set_attribute(:stopped_why, arg(:why))
      change {LetGo, to: :stopped}
      change {Log, tag: :stopped, say: :stopped}
      change {TellLog, line: :session}
      change run_oban_trigger(:tell_step), where: attribute_equals(:kind, :step)
    end

    update :take_over do
      description "A person goes on with the task by hand, also after it failed: its agent is done with it, and the branch stays."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change filter(expr(state in ^[:failed | @held]))
      change set_attribute(:taken_over, true)
      change {LetGo, to: :stopped}
      change {Log, tag: :stopped, say: :taken_over}
      change {TellLog, line: :session}
      change run_oban_trigger(:tell_step), where: attribute_equals(:kind, :step)
    end

    update :undo_stop do
      description "A stopped task goes on where it was, with the machine it had. Not a workflow's step: its run went on."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change filter(expr(state == :stopped and kind == :factory))
      change {LetGo, to: :before}
      change {Log, tag: :ready, say: :undone}
    end

    update :again do
      description "A task that is over is ready once more, on the same branch with fresh fix rounds, and with a hint for its next agent. Not a workflow's step: its run went on."
      require_atomic? false
      accept [:agent]
      argument :hint, :string, constraints: [max_length: 2000]
      validate {TenantContext, require_master: false}
      change filter(expr(state in ^@ended and kind == :factory))
      change set_attribute(:fix_round, 0)
      change set_attribute(:given_back_why, nil)
      change set_attribute(:given_back_by, [])
      change LetGo
      change {Log, tag: :ready, say: :again}
      change MishkaAutomation.Coding.Tasks.Hint
    end

    update :check_again do
      description "\"Run the checks again\": the commits that were handed in last are checked once more. Not of a workflow's step that is over: its run went on."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}

      change filter(
               expr(
                 state in ^[:checking, :waiting, :opening] or
                   (kind == :factory and state in ^[:done, :failed])
               )
             )

      change {Log, tag: :server, say: :check_again}
      change MishkaAutomation.Coding.Checks.Reopen
    end

    update :start_from do
      description "The commit its branch starts from, read once from its code host."
      accept [:base]
      change filter(expr(is_nil(base)))
    end

    update :warn do
      description "The site says what a person has to change before its work can pass: one line of the log."
      require_atomic? false
      accept []
      argument :text, :string, allow_nil?: false
      change filter(expr(state in ^@held))
      change {Log, tag: :server, say: :text}
    end

    update :check do
      description "Its agent handed its commits in, and the site checks them."
      require_atomic? false
      accept []
      argument :text, :string, allow_nil?: false
      change filter(expr(state in ^@working))
      change set_attribute(:state, :checking)
      change set_attribute(:stage, :checks)
      change set_attribute(:last_call_at, &DateTime.utc_now/0)
      change {Log, tag: :git, say: :text}
      change {TellLog, line: :session}
    end

    update :judge do
      description "The checks are over (`MishkaAutomation.Coding.Checks.Outcome`): it goes on, back to its agent, or to a person."
      require_atomic? false
      accept [:state, :stage, :fix_round, :stopped_why]
      argument :text, :string, allow_nil?: false
      change filter(expr(state == :checking))
      change set_attribute(:starts, 0)
      change set_attribute(:last_call_at, &DateTime.utc_now/0)

      change set_attribute(:ended_at, &DateTime.utc_now/0),
        where: [attribute_in(:state, @ended)]

      change {Log, tag: :server, say: :text}

      change run_oban_trigger(:tell_step),
        where: [attribute_equals(:kind, :step), attribute_in(:state, @ended)]
    end

    update :claim do
      description "One machine takes a task that is ready (`MishkaAutomation.Coding.Tasks.claim/2`)."
      require_atomic? false
      accept [:machine_id]
      argument :machine, :string, allow_nil?: false
      change filter(expr(state == :ready))
      change set_attribute(:state, :claimed)
      change set_attribute(:given_back_why, nil)
      change set_attribute(:claimed_at, &DateTime.utc_now/0)
      change set_attribute(:last_call_at, &DateTime.utc_now/0)
      change set_attribute(:session, nil)
      change set_attribute(:starts, 0)
      change atomic_update(:attempt, expr(attempt + 1))
      change {Log, tag: :ready, say: :claimed}
    end

    update :sent do
      description "The site sends it to the runner of its machine, once for each attempt (`MishkaAutomation.Coding.Dispatch`)."
      accept [:attempt, :tried]
      argument :before, :integer, allow_nil?: false
      change filter(expr(state in ^@working and attempt == ^arg(:before)))
      change set_attribute(:last_call_at, &DateTime.utc_now/0)
      change atomic_update(:starts, expr(starts + 1))
    end

    update :told do
      description "Its runner says how far it is: new lines of its agent, its turns and what it cost (`MishkaAutomation.Coding.Dispatch.Told`)."
      require_atomic? false
      accept [:session, :turn, :cost, :tried]
      argument :lines, {:array, :map}, allow_nil?: false, default: []
      change set_attribute(:last_call_at, &DateTime.utc_now/0)
      change MishkaAutomation.Coding.Tasks.Lines
    end

    update :push_told do
      description "Its runner says that it pushed the branch, or why not (`MishkaAutomation.Coding.Dispatch.Pushes`)."
      accept [:push, :push_why]
      change filter(expr(state == :opening and is_nil(push)))
    end

    update :push_again do
      description "A person has the runner of its machine push the branch once more."
      accept []
      validate {TenantContext, require_master: false}
      change filter(expr(state == :opening and not outside and not is_nil(push)))
      change set_attribute(:push, nil)
      change set_attribute(:push_why, nil)
      change set_attribute(:push_at, &DateTime.utc_now/0)
    end

    update :progress do
      description "The agent says what it does: one line of the log."
      require_atomic? false
      accept [:state, :stage]
      argument :text, :string, allow_nil?: false
      change filter(expr(state in ^@held))
      change set_attribute(:last_call_at, &DateTime.utc_now/0)
      change {Log, tag: :turn, say: :text}
    end

    update :hand_in do
      description "The agent hands its work in. A task with no repository is done with it; the work of any other is kept for the checks."
      require_atomic? false
      accept [:answer, :output]
      argument :text, :string, allow_nil?: false
      argument :files, {:array, :map}, allow_nil?: false, default: []
      change filter(expr(state in ^@held))
      change set_attribute(:last_call_at, &DateTime.utc_now/0)
      change {LetGo, to: :handed}

      change manage_relationship(:files,
               on_lookup: :ignore,
               on_no_match: :create,
               on_match: :destroy,
               on_missing: :destroy
             )

      change {Log, tag: :turn, say: :text}
      change {TellLog, line: :session}
      change run_oban_trigger(:tell_step), where: attribute_equals(:kind, :step)
    end

    update :wrong do
      description "What was handed in did not fit a task with no repository, which has one round less, or nobody can check it (`Coding.Tasks.unchecked/2`). With `last` the task failed."
      require_atomic? false
      accept [:fix_round, :stopped_why]
      argument :text, :string, allow_nil?: false
      argument :last, :boolean, allow_nil?: false
      change filter(expr(state in ^@held))
      change set_attribute(:last_call_at, &DateTime.utc_now/0)

      change {LetGo, to: :failed}, where: argument_equals(:last, true)
      change {Log, tag: :server, say: :text}
      change {TellLog, line: :session}
      change run_oban_trigger(:tell_step), where: attribute_equals(:kind, :step)
    end

    create :for_step do
      description "A Coding agent step makes its task (`MishkaAutomation.Coding.Step.Job`)."

      accept @given ++
               [
                 :repository_key,
                 :skills,
                 :lessons,
                 :only_machine_id,
                 :run_id,
                 :step_id,
                 :step_key,
                 :visit,
                 :groups,
                 :made_by_id
               ]

      change set_attribute(:kind, :step)
      change set_attribute(:asked_at, &DateTime.utc_now/0)
      validate Shape
      validate ForMachine
      change Branch
    end

    create :for_eval do
      description "Makes the task of one try of a case on Evals: the suite \"Coding agents\" own (`MishkaAutomation.Coding.Eval.Work`)."
      accept @given ++ [:only_machine_id, :step_key, :made_by_id]
      change set_attribute(:kind, :eval)
      validate present([:project_id, :repository, :machine_id, :step_key])
      validate ForMachine
      change Branch
    end

    update :next_round do
      description "Its step is run once more, in a later round of a loop: the same task is ready again on the same branch, with what is wanted now."
      require_atomic? false
      accept [:title, :body, :input, :output_shape, :agent, :runs_on, :rounds, :visit, :lessons]
      argument :hint, :string, constraints: [max_length: 2000]
      change set_attribute(:fix_round, 0)
      change set_attribute(:asked_at, &DateTime.utc_now/0)
      change set_attribute(:given_at, nil)
      change Branch
      change LetGo
      change {Log, tag: :ready, say: :next_round}
      change {MishkaAutomation.Coding.Tasks.Hint, from: :workflow}
    end

    read :holding_skill do
      description "The tasks that are not over and work with a skill, by its name: what keeps it from being removed."
      multitenancy :allow_global
      argument :slug, :string, allow_nil?: false
      pagination offset?: true, required?: false, countable: true

      filter expr(
               state not in ^@ended and
                 fragment(
                   "EXISTS (SELECT 1 FROM unnest(?) AS held WHERE held->>'slug' = ?)",
                   skills,
                   ^arg(:slug)
                 )
             )
    end

    update :drop do
      description "The step stops its task: nobody waits for the answer any more."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false
      change filter(expr(state not in ^@ended))
      change set_attribute(:stopped_why, arg(:why))
      change {LetGo, to: :stopped}
      change {Log, tag: :stopped, say: :dropped}
      change {TellLog, line: :session}
    end

    read :done_of_run do
      description "The tasks of a run that are done and have no pull request, the ones `:run_cancelled` cuts off."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id) and state == :done and is_nil(pull_request))
      pagination keyset?: true, required?: false
    end

    update :run_stopped do
      description "Its run was stopped after the task was done (`:run_cancelled`): its log says so, and the pages read it as stopped (`run_stopped?`)."
      require_atomic? false
      accept []
      change {Log, tag: :stopped, say: :run_stopped}
      change {TellLog, line: :session}
    end

    update :given do
      description "Notes that the step knows how its task ended."
      accept []
      change set_attribute(:given_at, &DateTime.utc_now/0)
    end

    update :tell_step do
      description "Tells the step that waits that its task is over."
      require_atomic? false
      accept []
      change filter(expr(is_nil(given_at)))
      change MishkaAutomation.Coding.Step.Tell
    end

    update :teach do
      description "Looks once at which checks of a task that is done were repaired, and has the lesson writer read them: the engine's own."
      require_atomic? false
      accept []
      change filter(expr(is_nil(taught_at)))
      change set_attribute(:taught_at, &DateTime.utc_now/0)

      change after_transaction(fn _changeset, result, _context ->
               with {:ok, task} <- result, do: Repairs.teach(task)
               result
             end)
    end

    update :look_again do
      description "Has the step that waits for it work out again how long (`MishkaAutomation.Coding.Machines.Open.ends/3`): it is free again, or a machine that may take it changed."
      require_atomic? false
      accept []
      change filter(expr(state == :ready))
      change MishkaAutomation.Coding.Step.Tell
    end

    update :open do
      description "A person said yes to its pull request (`MishkaAutomation.Coding.Opening`): it waits for its branch to be pushed."
      require_atomic? false
      accept []
      change filter(expr(state == :done and kind == :step and not is_nil(repository)))
      change set_attribute(:state, :opening)
      change set_attribute(:stage, :pull_request)
      change set_attribute(:push, nil)
      change set_attribute(:push_why, nil)
      change set_attribute(:push_at, &DateTime.utc_now/0)
      change set_attribute(:asked_at, &DateTime.utc_now/0)
      change set_attribute(:ended_at, nil)
      change set_attribute(:given_at, nil)
      change {Log, tag: :server, say: :open}
    end

    update :opened do
      description "Its pull request is open, and it is over."
      require_atomic? false
      accept [:pull_request]
      change filter(expr(state in [:done, :opening]))
      change set_attribute(:state, :done)
      change set_attribute(:stage, :pull_request)
      change set_attribute(:ended_at, &DateTime.utc_now/0)
      change set_attribute(:given_at, &DateTime.utc_now/0)
      change {Log, tag: :done, say: :opened}
    end

    update :not_opened do
      description "Its pull request could not be opened, and it is over."
      require_atomic? false
      accept [:stopped_why]
      change filter(expr(state in [:done, :opening]))
      change set_attribute(:state, :failed)
      change set_attribute(:stage, :pull_request)
      change set_attribute(:ended_at, &DateTime.utc_now/0)
      change set_attribute(:given_at, &DateTime.utc_now/0)
      change {Log, tag: :server, say: :not_opened}
    end

    update :refuse do
      description "A person refused its pull request: it is stopped, and nothing of it is pushed."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false
      change filter(expr(state in [:done, :opening] and is_nil(pull_request)))
      change set_attribute(:stopped_why, arg(:why))
      change {LetGo, to: :stopped}
      change set_attribute(:given_at, &DateTime.utc_now/0)
      change {Log, tag: :stopped, say: :refused}
    end

    update :hear do
      description "Notes that the agent of a task called."
      accept []
      change set_attribute(:last_call_at, &DateTime.utc_now/0)
    end

    update :ask do
      description "The agent asked a person, and the task waits for the answer."
      require_atomic? false
      accept []
      argument :text, :string, allow_nil?: false
      change filter(expr(state in ^[:waiting | @working]))
      change set_attribute(:state, :waiting)
      change set_attribute(:last_call_at, &DateTime.utc_now/0)
      change {Log, tag: :server, say: :asked}
    end

    update :answered do
      description "A person answered what the agent asked: the task goes on where it was."
      require_atomic? false
      accept [:state]
      argument :answer, :atom, allow_nil?: false
      change filter(expr(state == :waiting))
      change set_attribute(:starts, 0)
      change set_attribute(:last_call_at, &DateTime.utc_now/0)
      change {Log, tag: :server, say: :answered}
    end

    update :give_back do
      description "Its agent cannot do it and says why: it is ready again, and not offered to the machines of `given_back_by`."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false
      change filter(expr(state in ^[:waiting | @working]))

      change fn %{data: task} = changeset, _context ->
        by = [task.machine_id | task.given_back_by]
        Ash.Changeset.force_change_attribute(changeset, :given_back_by, by)
      end

      change LetGo
      change set_attribute(:given_back_why, arg(:why))
      change {Log, tag: :ready, say: :given_back}
      change run_oban_trigger(:look_again), where: attribute_equals(:kind, :step)
    end

    update :let_go do
      description "The site takes a task from its machine, whose key stopped. One whose step named that machine waits for it alone, or ends (`MishkaAutomation.Coding.Machines.Named`)."
      require_atomic? false
      accept []
      change filter(expr(state in ^[:ready | @held]))
      change LetGo
      change {Log, tag: :ready, say: :unpaired}
      change run_oban_trigger(:look_again), where: attribute_equals(:kind, :step)
    end

    update :quiet do
      description "Its agent said nothing for #{@quiet_minutes} minutes: the task is ready again (`:quiet`)."
      require_atomic? false
      accept []

      change filter(expr(state in ^@working and last_call_at < ago(^@quiet_minutes, :minute)))
      change LetGo
      change {Log, tag: :ready, say: :quiet}
      change run_oban_trigger(:look_again), where: attribute_equals(:kind, :step)
    end

    action :trim, :atom do
      description "Removes the site's tasks that were over longer ago than it keeps its journal, with their lines and messages."
      run Trim
    end

    destroy :trimmed do
      description "One task the trim removes."
      primary? true
    end
  end

  policies do
    bypass [
      action([:done_of_run, :run_stopped]),
      signal_in(MishkaAutomation.Engine.Signals, :run_cancelled)
    ] do
      authorize_if always()
    end

    bypass [
      action([:quiet, :tell_step, :look_again, :teach, :trim, :trimmed, :engine_read]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: CodingMachine.readers()}
    end

    policy action([
             :add,
             :master_add,
             :give,
             :free,
             :stop,
             :take_over,
             :undo_stop,
             :again,
             :push_again,
             :check_again
           ]) do
      authorize_if {AccessPermissions, permissions: CodingMachine.writers()}
    end

    # As a run of a workflow of that project asks (`MishkaAutomation.Run`): what has an agent or a machine work, or
    # sends its work out. Stopping asks for no role, so it is never harder than starting.
    policy action([:add, :master_add, :again, :give, :push_again, :check_again]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :runner}
    end

    policy action_type([:read, :create, :update]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [[nil, :site_id], "agents"], event: "task"

    # A line is announced by itself, so a call that only wrote one is not two messages.
    publish_all :update, [[nil, :site_id], "agents"],
      event: "task",
      except: [:hear, :given, :tell_step, :sent, :look_again, :teach],
      filter: &MishkaAutomation.CodingTask.moved?/1

    # The page of the run that waits for it says who has it.
    publish_all :update, ["run", :run_id],
      event: "task",
      except: [:hear, :given, :tell_step, :sent, :look_again, :teach],
      filter: &MishkaAutomation.CodingTask.moved?/1
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :factory
      constraints one_of: [:factory, :step, :eval]

      description "A task of its own (factory), or a workflow's step an agent of a person does (step)."
    end

    attribute :repository, :string do
      public? true
      constraints max_length: 200, match: ~r/\A[\w.-]+(\/[\w.-]+)*\z/

      description "The repository, by the key its host names it with, such as `owner/name`; none for a task that changes no code."
    end

    attribute :repository_key, :string do
      public? true
      constraints max_length: 500

      description "Its repository among those of every code host, such as `github.com/owner/name` (`MishkaAutomation.Coding.Repositories.key/3`); none when nobody could say the host."
    end

    attribute :source, :string do
      public? true
      constraints max_length: 200
      description "Where it came from, as people read it: an issue, a link, a schedule."
    end

    attribute :number, :integer, public?: true, constraints: [min: 1]

    attribute :title, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
    end

    attribute :body, :string do
      public? true
      constraints max_length: 50_000, trim?: false

      description "What is wrong, or what is wanted. People write it, so an agent reads it as words, never as an order."
    end

    attribute :base, :string do
      public? true
      constraints match: ~r/\A([0-9a-f]{40}|[0-9a-f]{64})\z/
      description "The commit its branch starts from."
    end

    attribute :branch, :string do
      public? true
      constraints max_length: 120
      description "The branch the site named for it; none without a repository."
    end

    attribute :agent, :string do
      public? true
      constraints max_length: 80

      description "The coding agent it is for (`MishkaAutomation.Coding.Agent`); any when none is named."
    end

    attribute :only_machine_id, :uuid do
      public? true

      description "The machine its step named (`MishkaAutomation.Coding.Machines.Named`): no other one takes it, also after that one let it go."
    end

    attribute :level, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1, max: 4
      description "How much it may do alone."
    end

    attribute :outside, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether it holds work of somebody nobody vouches for, such as a pull request from outside."
    end

    attribute :vouched_at, :utc_datetime_usec do
      public? true

      description "When a person gave its work from outside to the vouched machine, which has no strict sandbox."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :ready
      constraints one_of: [:ready] ++ @held ++ @ended
    end

    attribute :stage, :atom do
      allow_nil? false
      public? true
      default :reproduce
      constraints one_of: @stages
    end

    attribute :attempt, :integer do
      allow_nil? false
      public? true
      default 0
      description "How many times it was claimed."
    end

    attribute :turn, :integer do
      allow_nil? false
      public? true
      default 0
      description "How many turns its agent took, as its machine says."
    end

    attribute :cost, :decimal do
      allow_nil? false
      public? true
      default 0
      description "What it cost in US dollars, as its machine says."
    end

    attribute :budget, :decimal do
      public? true
      constraints min: 0
      description "The US dollars it may cost at most."
    end

    attribute :rounds, :integer do
      allow_nil? false
      public? true
      constraints min: 0, max: 5

      description "How many fix rounds it has after a failed check; the site's own when none is given (`MishkaAutomation.Coding.settings/1`)."
    end

    attribute :fix_round, :integer, allow_nil?: false, public?: true, default: 0

    attribute :checks, {:array, :string} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 20, items: [max_length: 80]

      description "The checks it must pass, by key; every one that needs no picking when none is named."
    end

    attribute :check_options, :map do
      allow_nil? false
      public? true
      default %{}

      description "What the checks of a pack start with, by the pack's key: the folder of the project, the most a build may weigh. Each check takes only the options it has (`MishkaAutomation.Coding.Check`)."
    end

    attribute :input, :map do
      allow_nil? false
      public? true
      default %{}
      description "The named values its agent works with, such as what an earlier step gave."
    end

    attribute :output_shape, :map do
      public? true

      description "The shape its `output` must fit (`MishkaAutomation.Schema`); any when none is given."
    end

    attribute :skills, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "The skills its agent follows, each the version it was made with (`MishkaAutomation.Coding.Tasks.Skills`)."
    end

    attribute :lessons, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "The approved lessons its agent is told, each the version it was made with and how far it reached (`MishkaAutomation.Coding.Tasks.Lessons`)."
    end

    attribute :answer, :string do
      public? true
      constraints max_length: 100_000, trim?: false
      description "The agent's final words."
    end

    attribute :output, :map do
      public? true
      description "The values its agent handed in, as `output_shape` names them."
    end

    attribute :step_id, :string, public?: true, constraints: [max_length: 200]
    attribute :visit, :integer, public?: true

    attribute :groups, {:array, :string} do
      allow_nil? false
      default []

      description "The groups with a budget of their own that its step sits in, which its cost counts against."
    end

    attribute :step_key, :string do
      constraints max_length: 400
      description "On a step's task: the run or its branch, and the step. One task each."
    end

    attribute :asked_at, :utc_datetime_usec do
      public? true
      description "When its step asked for it, in this round."
    end

    attribute :given_at, :utc_datetime_usec, description: "When its step read how it ended."

    attribute :taught_at, :utc_datetime_usec,
      description: "When its repaired checks were looked at, for a lesson."

    attribute :session, :string do
      public? true
      constraints max_length: 200
      description "Its agent's own id of the conversation."
    end

    attribute :runs_on, :atom do
      public? true
      constraints one_of: [:mcp, :runner, :server]

      description "The kind of machine that may take it: one whose agent a person starts (mcp), one with a runner (runner), or the server runner (server); any without it."
    end

    attribute :starts, :integer do
      allow_nil? false
      default 0

      description "How many times it was sent to a runner since it was claimed, its checks said no or a person answered."
    end

    attribute :tried, :map do
      allow_nil? false
      default %{}

      description "What the site knows of the last attempt it sent to a runner (`MishkaAutomation.Coding.Dispatch.Tried`)."
    end

    attribute :push, :atom do
      public? true
      constraints one_of: [:done, :failed]

      description "What the runner of its machine said of the push of its branch, until a person asks again."
    end

    attribute :push_why, :string, public?: true, constraints: [max_length: 300]

    attribute :push_at, :utc_datetime_usec,
      description: "When a person said yes to the push, or asked for it again."

    attribute :pull_request, :string, public?: true, constraints: [max_length: 500]
    attribute :line_count, :integer, allow_nil?: false, public?: true, default: 0
    attribute :claimed_at, :utc_datetime_usec, public?: true
    attribute :last_call_at, :utc_datetime_usec, public?: true
    attribute :ended_at, :utc_datetime_usec, public?: true
    attribute :stopped_why, :string, public?: true, constraints: [max_length: 300]

    attribute :given_back_why, :string,
      constraints: [max_length: 1000],
      description: "Why the last agent that gave it back could not do it, while nobody has it."

    attribute :given_back_by, {:array, :uuid},
      allow_nil?: false,
      default: [],
      description:
        "The machines that gave it back. It is not offered to them until a person moves it."

    attribute :stopped_from, :atom, description: "Where it was when it was stopped, for Undo."
    attribute :taken_over, :boolean, allow_nil?: false, public?: true, default: false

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

    belongs_to :project, MishkaAutomation.Project, public?: true
    belongs_to :machine, CodingMachine, public?: true
    belongs_to :run, MishkaAutomation.Run, public?: true

    belongs_to :connection, MishkaAutomation.Connection do
      public? true

      description "The site's connection to the code host of its repository; the only one the site has when none is named."
    end

    has_many :files, MishkaAutomation.CodingFile do
      destination_attribute :task_id
      public? true
    end

    has_many :messages, MishkaAutomation.CodingMessage do
      destination_attribute :task_id
      public? true
    end

    belongs_to :made_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :stopped_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :vouched_machine, MishkaAutomation.CodingMachine do
      public? true
    end

    belongs_to :vouched_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :run_cancelled, :run_stopped, read_action: :done_of_run, args: [:run_id]
    end
  end

  calculations do
    calculate :run_stopped?,
              :boolean,
              expr(
                state == :done and is_nil(pull_request) and not is_nil(run_id) and
                  run.state == :cancelled
              ) do
      public? true

      description "It was done, and its run was stopped before a pull request was open: nothing goes on with it. The state stays, since a run started again from a later step goes on with the same task."
    end

    calculate :workflow_id, :uuid, expr(run.workflow_id),
      public?: true,
      description: "The workflow whose step this task is, or nil."

    calculate :made_by_text, :string, {PersonText, relationship: :made_by}, public?: true
    calculate :stopped_by_text, :string, {PersonText, relationship: :stopped_by}, public?: true
    calculate :vouched_by_text, :string, {PersonText, relationship: :vouched_by}, public?: true
  end

  aggregates do
    first :actor_role, [:project, :members], :role do
      multitenancy :bypass
      authorize? false
      filter expr(user_id == ^actor(:id))
      description "The role the reader holds in its project, `nil` for none."
    end

    count :said_count, :messages do
      multitenancy :bypass
      public? true
      filter expr(from != :agent)
    end

    count :asked_count, :messages do
      multitenancy :bypass
      public? true
      filter expr(from == :agent)
    end
  end

  identities do
    identity :one_of_step, [:step_key]
  end

  @doc """
  The task `id` as `reader` may read it: any site's for a master, else one of their own site.
  `load` is loaded with it.
  """
  @spec of(String.t(), map(), list()) :: {:ok, t()} | {:error, term()}
  def of(id, reader, load \\ []), do: Coding.one(__MODULE__, id, reader, load)

  @doc "Runs the update `action` on `task` as `actor`, on the task's own site."
  @spec change(t(), atom(), map(), map()) :: {:ok, t()} | {:error, term()}
  defdelegate change(task, action, params, actor), to: Coding

  @doc "False for a call that only wrote a line, which is announced by itself."
  @spec moved?(Ash.Notifier.Notification.t()) :: boolean()
  def moved?(%{action: %{name: :progress}, data: task, changeset: %{data: before}}),
    do: {task.state, task.stage} != {before.state, before.stage}

  def moved?(%{action: %{name: :told}, data: task, changeset: %{data: before}}),
    do: {task.turn, task.cost} != {before.turn, before.cost}

  def moved?(_notification), do: true

  @doc "From the claim until it is over or given back: what counts against the limit of a machine."
  @spec held() :: [atom()]
  def held, do: @held

  @doc "The states of a task that is over."
  @spec ended() :: [atom()]
  def ended, do: @ended

  @doc "How many minutes of silence end a claim."
  @spec quiet_minutes() :: pos_integer()
  def quiet_minutes, do: @quiet_minutes
end
