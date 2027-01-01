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

  One check of one coding task makes one review, so two jobs at the same moment ask once.

  Whoever may see the project it is of reads it. Only the site itself writes it. It goes with its run or its task.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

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

    identity_wheres_to_sql one_of_task: "task_id IS NOT NULL"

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
    policy action([:open, :finish]) do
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
    belongs_to :workflow, MishkaAutomation.Workflow, public?: true
    belongs_to :run, MishkaAutomation.Run, public?: true
    belongs_to :task, MishkaAutomation.CodingTask, public?: true
    belongs_to :note, MishkaAutomation.KnowledgeNote, public?: true
  end

  identities do
    identity :one_of_task, [:task_id, :check], where: expr(not is_nil(task_id))
  end
end
