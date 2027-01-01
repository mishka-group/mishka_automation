# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LessonEvidence do
  @moduledoc """
  One thing a lesson rests on (#423): an answer a person refused, or a check that failed in one round of
  some work and passed in a later one. A lesson may rest on many, and every one is added to, never changed.

  | `kind` | What it is |
  |---|---|
  | `:answer` | a person refused an answer or sent it back (`card`) |
  | `:check` | a step's check failed, and passed after a repair |
  | `:coding` | a check of a coding task failed in one round of what was handed in, and passed in a later one (`task`) |
  | `:agent` | an agent read a run over the MCP hub and proposed the lesson |
  | `:reading` | a person read a run and said what was wrong |
  | `:finding` | a person wrote the lesson from a finding |

  It names the run or the task, the step and the check, the finding's sentence and both rounds. It never
  holds a piece of an answer: a page reads that from the run, for who may open the run. It stays when its run or its
  task is deleted, and goes with its lesson.

  `outside` says that the work had read words somebody outside the site wrote (ADR 0100). It is never taken
  back: a lesson with one such row is marked for good (`MishkaAutomation.Learning.Evidence.outside/2`).

  Whoever may read the lesson reads it. Only the site itself writes it, with the lesson or later
  (`MishkaAutomation.Learning.Evidence`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @kinds [:answer, :check, :coding, :agent, :reading, :finding]
  @readers [
    "admin:dashboard:automation:knowledge",
    "admin:api:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory",
    "admin:dashboard:automation:knowledge:share",
    "admin:api:automation:knowledge:share"
  ]

  @doc "The kinds of evidence, see the moduledoc."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  postgres do
    table "mishka_automation_lesson_evidence"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :note, on_delete: :delete
      reference :run, on_delete: :nilify
      reference :task, on_delete: :nilify
      reference :card, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:note_id, :inserted_at], all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:task_id], where: "task_id IS NOT NULL", all_tenants?: true
      index [:card_id], where: "card_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "What the lessons of the person's own site rest on. Filter by `note_id`."
      primary? true

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 25,
                 required?: false
    end

    create :keep do
      description "Keeps one thing a lesson rests on: written with the lesson, or added to it, by the site itself."

      accept [
        :note_id,
        :kind,
        :run_id,
        :task_id,
        :card_id,
        :step_id,
        :check,
        :check_name,
        :said,
        :failed_round,
        :passed_round,
        :outside
      ]
    end
  end

  policies do
    policy action(:keep) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if {KnowledgeReach, of: :version}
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
      constraints one_of: @kinds
    end

    attribute :step_id, :string, public?: true, constraints: [max_length: 200]

    attribute :check, :string do
      public? true
      constraints max_length: 120
      description "The key of the check that failed and passed."
    end

    attribute :check_name, :string do
      public? true
      constraints max_length: 160

      description "The name the step's list gave the check: two rules of one kind are two checks."
    end

    attribute :said, :string do
      # A check prints what the work holds, so no agent of the hub is told it: a page reads it.
      public? false
      constraints max_length: 300

      description "The finding's sentence, never a piece of the answer. For a page, never for an agent."
    end

    attribute :failed_round, :integer, public?: true
    attribute :passed_round, :integer, public?: true

    attribute :outside, :boolean do
      allow_nil? false
      public? true
      description "Whether the work had read words somebody outside the site wrote."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :note, MishkaAutomation.KnowledgeNote do
      read_action :of_version
      allow_nil? false
      public? true
    end

    belongs_to :run, MishkaAutomation.Run, public?: true
    belongs_to :task, MishkaAutomation.CodingTask, public?: true
    belongs_to :card, MishkaAutomation.Wait, public?: true

    has_many :findings, MishkaAutomation.Finding do
      public? true
      destination_attribute :evidence_id
      description "The findings of the repair it is, or the one a person wrote the lesson from."
    end
  end
end
