# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SkillUse do
  @moduledoc """
  One use of a skill by a step's visit in a run (#262): the skill (its row, or only its name for
  a plugin's skill), the live version it sent, the run, the step and its run row, the workflow,
  and whether it was `loaded` (its `SKILL.md` was in the step's prefix) or `not_needed` (a step
  or a bot that sees only its name did not pick it, #260), or `off` (the skill was turned off, so
  the step ran without it). `files_read` are the other files of
  the skill the model asked for, `tokens` what the skill added to the call.

  One row a skill for each step's visit, written again by the same key when the step's call is
  asked once more (its typed answer did not fit): `:record`, the step's own
  (`MishkaAutomation.Skills.Uses`), of an AI step and of a coding agent's. The counts of the Library (steps that used it, the share of
  their runs that loaded it) are aggregates over these rows, of the reader's site
  (`MishkaAutomation.Skills.library/2`). Read by whoever reads runs or the Library; it goes with
  its run. Each is announced on `automation:skill_use:[<site_id>:]recorded`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @readers [
    "admin:dashboard:automation:run",
    "admin:api:automation:run",
    "admin:dashboard:automation:library",
    "admin:api:automation:library"
  ]
  @system [:record, :file_read, :counts]

  postgres do
    table "mishka_automation_skill_uses"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :skill, on_delete: :nilify
    end

    custom_indexes do
      index [:run_id], all_tenants?: true
      index [:skill_id], where: "skill_id IS NOT NULL", all_tenants?: true
      index [:skill_slug]
    end
  end

  actions do
    defaults [:read]

    read :counts do
      description "The uses of one skill by its name, of one site or of every site: the system's own, for the Library's counts of a plugin's skill."
      multitenancy :bypass
      argument :site_id, :uuid, allow_nil?: true
      argument :slug, :string, allow_nil?: false

      filter expr(
               skill_slug == ^arg(:slug) and (is_nil(^arg(:site_id)) or site_id == ^arg(:site_id))
             )
    end

    create :record do
      description "Keeps one use of a skill by a step's visit, once by its run, step, visit and skill: the AI step's own. A call asked again (a typed step's retry) that read less keeps the row as it is."

      accept [
        :skill_id,
        :skill_slug,
        :version,
        :run_id,
        :step_id,
        :step_run_id,
        :visit,
        :workflow_id,
        :step_key,
        :state,
        :files_read,
        :tokens
      ]

      upsert? true
      upsert_identity :one_use
      upsert_fields [:version, :state, :files_read, :tokens]
      upsert_condition expr(upsert_conflict(:tokens) > tokens)
    end

    update :file_read do
      description "Adds one file of the skill that was read, once, with its tokens: a coding agent's own, which reads them one by one."
      accept []
      argument :path, :string, allow_nil?: false
      argument :more, :integer, allow_nil?: false
      change filter(expr(fragment("NOT (? = ANY(?))", ^arg(:path), files_read)))

      change atomic_update(
               :files_read,
               expr(fragment("array_append(?, ?)", files_read, ^arg(:path))),
               cast_atomic?: false
             )

      change atomic_update(:tokens, expr(tokens + ^arg(:more)))
    end
  end

  policies do
    bypass [action(@system), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:skill_use"

    publish :record, [[nil, :site_id], "recorded"]
    publish :file_read, [[nil, :site_id], "recorded"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :skill_slug, :string do
      allow_nil? false
      public? true
      constraints max_length: 40
      description "The skill's name, kept for a plugin's skill that has no row."
    end

    attribute :version, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1
      description "The number of the version it sent."
    end

    attribute :step_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
    end

    attribute :step_run_id, :uuid do
      public? true
      description "The step's run row of this visit."
    end

    attribute :visit, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1
    end

    attribute :workflow_id, :uuid do
      public? true
    end

    attribute :step_key, :string do
      allow_nil? false
      public? true
      constraints max_length: 200

      description "The workflow and the step (`workflow_id:step_id`), so the steps that used a skill are counted once each."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :loaded
      constraints one_of: [:loaded, :not_needed, :off]

      description "Loaded (its SKILL.md was sent), not needed (seen by name only and not picked) or off (the skill was turned off)."
    end

    attribute :files_read, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The skill's other files the model asked for."
    end

    attribute :tokens, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "The tokens the skill added to the call: SKILL.md and the files read."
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

    belongs_to :skill, MishkaAutomation.Skill do
      public? true
      description "The skill's row; nil for a plugin's skill."
    end

    belongs_to :run, MishkaAutomation.Run do
      allow_nil? false
      public? true
    end
  end

  calculations do
    calculate :workflow_name, :string, expr(run.workflow.name) do
      public? true
    end

    calculate :step_name,
              :string,
              expr(
                fragment(
                  "(SELECT s.v ->> 'name' FROM jsonb_array_elements(CASE WHEN jsonb_typeof(? -> 'steps') = 'array' THEN ? -> 'steps' ELSE '[]'::jsonb END) AS s(v) WHERE s.v ->> 'id' = ? LIMIT 1)",
                  run.definition || run.version.definition,
                  run.definition || run.version.definition,
                  step_id
                )
              ) do
      public? true
      description "The step's name in the version its run is pinned to."
    end
  end

  identities do
    identity :one_use, [:run_id, :step_id, :visit, :skill_slug]
  end
end
