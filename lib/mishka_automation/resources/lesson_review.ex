# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LessonReview do
  @moduledoc """
  One time the lesson writer was asked, or would have been (#423, `MishkaAutomation.Learning.Writer`): of which
  work and which check, what came of it and why, which model it was and what it cost.

  | `state` | When |
  |---|---|
  | `:asked` | the model is asked. One that stays so was asked when the site went down: it is not asked again |
  | `:done` | it is over, and `came` says what of it |
  | `:skipped` | nobody was asked, and `why` says so: a limit, no model, AI switched off |

  | `came` | What came of it |
  |---|---|
  | `:nothing` | no lesson is in it, which is a good answer |
  | `:new` | a lesson that waits for a person (`note`) |
  | `:same` | a lesson there is says it already (`note`): this work is one more thing it rests on |
  | `:replaces` | a lesson that waits and would take the place of one (`note`) |
  | `:dropped` | what the model wrote could not be kept |

  One check of one coding task makes one review, and so does one check of one step of a run, so two jobs at the same
  moment ask once.

  Whoever may see the project it is of reads it. Only the site itself writes it. It goes with its run or its task.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaAutomation.Resources.Preparations.LessonReviewRows
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  postgres do
    table "mishka_automation_lesson_reviews"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :project, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :run, on_delete: :delete
      reference :task, on_delete: :delete
      reference :note, on_delete: :nilify
    end

    identity_wheres_to_sql one_of_task: "task_id IS NOT NULL",
                           one_of_step: "kind = 'check' AND run_id IS NOT NULL"

    custom_indexes do
      index [:site_id, :inserted_at]
      index [:project_id, :inserted_at], all_tenants?: true
      index [:workflow_id, :inserted_at], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:task_id], where: "task_id IS NOT NULL", all_tenants?: true
      index [:note_id], where: "note_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "Each time the lesson writer of the person's own site was asked or would have been, and what came of it."
      primary? true

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 25,
                 required?: false
    end

    read :rows do
      description "Each time the lesson writer was asked or would have been, the newest first, a page at a time, kept to a run, a coding task, a lesson, a workflow, a state or words of its check."
      argument :run_id, :uuid
      argument :step_id, :string, constraints: [max_length: 200]
      argument :task_id, :uuid
      argument :note_id, :uuid
      argument :workflow_id, :uuid
      argument :state, :atom, constraints: [one_of: [:asked, :done, :skipped]]
      argument :q, :string, constraints: [max_length: 120]
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare LessonReviewRows
    end

    read :master_rows do
      description "The same of every site, each with its site: a master on All sites."
      multitenancy :bypass
      argument :run_id, :uuid
      argument :step_id, :string, constraints: [max_length: 200]
      argument :task_id, :uuid
      argument :note_id, :uuid
      argument :workflow_id, :uuid
      argument :state, :atom, constraints: [one_of: [:asked, :done, :skipped]]
      argument :q, :string, constraints: [max_length: 120]
      validate {TenantContext, require_master: true}
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare LessonReviewRows
    end

    read :engine_read do
      description "Counts them on one site, or on every site for a master on All sites: the week's numbers' own (`MishkaAutomation.Learning.Week`)."
      multitenancy :allow_global
    end

    create :open do
      description "The lesson writer is asked about one piece of work, or would have been: its own."

      accept [
        :kind,
        :state,
        :project_id,
        :workflow_id,
        :run_id,
        :task_id,
        :step_id,
        :repository_key,
        :check,
        :check_name,
        :came,
        :why,
        :model,
        :cost,
        :note_id
      ]
    end

    update :finish do
      description "What came of it: the lesson writer's own."
      require_atomic? false
      accept [:state, :came, :why, :model, :cost, :note_id]
      change filter(expr(state == :asked))
    end
  end

  policies do
    policy action([:open, :finish, :engine_read]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      # The workflow a bot runs as is no project's to share.
      forbid_if expr(exists(workflow, not is_nil(bot_id)))
      authorize_if {ProjectRole, role: :viewer}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  # The page of its run and that of its coding task read it again.
  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    transform &__MODULE__.told/1

    publish_all :create, ["run", :run_id], event: "lesson"
    publish_all :update, ["run", :run_id], event: "lesson"

    publish_all :create, [[nil, :site_id], "agents"],
      event: "lesson",
      filter: &__MODULE__.of_task?/1

    publish_all :update, [[nil, :site_id], "agents"],
      event: "lesson",
      filter: &__MODULE__.of_task?/1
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
      constraints one_of: MishkaAutomation.LessonEvidence.kinds()
      description "What it was asked about, as `MishkaAutomation.LessonEvidence` names it."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :asked
      constraints one_of: [:asked, :done, :skipped]
    end

    attribute :step_id, :string, public?: true, constraints: [max_length: 200]

    attribute :repository_key, :string do
      public? true
      constraints max_length: 500
      description "The repository of a coding task, with its code host."
    end

    attribute :check, :string, public?: true, constraints: [max_length: 120]

    attribute :check_name, :string do
      public? true
      constraints max_length: 160

      description "The name the step's list gave the check: two rules of one kind are two checks."
    end

    attribute :came, :atom do
      public? true
      constraints one_of: [:nothing, :new, :same, :replaces, :dropped]
    end

    attribute :why, :string do
      # The model's own words of what it read, so no agent of the hub is told them: a page reads them.
      public? false
      constraints max_length: 500
      description "Why, in a sentence. For a page, never for an agent."
    end

    attribute :model, :string, public?: true, constraints: [max_length: 200]

    attribute :cost, :decimal do
      public? true
      description "In US dollars, when its price is known."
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

    belongs_to :project, MishkaAutomation.Project, allow_nil?: false, public?: true
    belongs_to :workflow, MishkaAutomation.Workflow, public?: true, read_action: :read_any
    belongs_to :run, MishkaAutomation.Run, public?: true, read_action: :read_any
    belongs_to :task, MishkaAutomation.CodingTask, public?: true
    belongs_to :note, MishkaAutomation.KnowledgeNote, public?: true
  end

  identities do
    identity :one_of_task, [:task_id, :check], where: expr(not is_nil(task_id))

    identity :one_of_step, [:run_id, :step_id, :check, :check_name],
      where: expr(kind == :check and not is_nil(run_id))
  end

  @doc "What a page hears of a change: of which work it is and its state, never why."
  @spec told(Ash.Notifier.Notification.t()) :: %{data: map()}
  def told(%{data: review}),
    do: %{data: Map.take(review, [:id, :site_id, :run_id, :task_id, :state])}

  @doc false
  def of_task?(%{data: %{task_id: task_id}}), do: task_id != nil
end
