# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SkillVersion do
  @moduledoc """
  One version of a `MishkaAutomation.Skill` (#262): its number (1 for the first), its state
  (`draft`, `live` or `replaced`), its `SKILL.md`'s description, what changed and who wrote it,
  and its files (`MishkaAutomation.SkillFile`). A skill has one live version at most (a partial
  identity): the one a step sends.

  It is live from `live_at` to `replaced_at`, once: going back makes a copy (`copy_of`, the number
  it copies), so a run reads the version that was live when it started
  (`MishkaAutomation.Skills.live/3`).

  Written only by its skill's own actions, through the skill's `:versions`
  (`MishkaAutomation.Resources.Changes.SkillFolder`, `SkillGoLive`, `SkillGoBack`,
  `SkillDraftDiscarded`); read by whoever reads its skill.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @readers [
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow",
    "admin:dashboard:automation:library",
    "admin:api:automation:library"
  ]

  postgres do
    table "mishka_automation_skill_versions"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :skill, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:skill_id], all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
    end

    identity_wheres_to_sql one_live: "state = 'live'"
  end

  actions do
    defaults [:read]

    create :write do
      description "A skill's new version with its files, written only by the skill's own create and new version."
      accept [:number, :description, :note, :by_id, :copy_of, :state]
      argument :files, {:array, :map}, allow_nil?: false
      change manage_relationship(:files, type: :create, on_no_match: {:create, :write})

      change set_attribute(:live_at, &DateTime.utc_now/0),
        where: [attribute_equals(:state, :live)]
    end

    destroy :discard do
      description "Drops a draft with its files, written only by its skill's discard and by the draft that takes its place."
      require_atomic? false
      validate attribute_equals(:state, :draft)
    end

    update :set_state do
      description "Makes a version live or replaced, written only by its skill's go live and go back."
      require_atomic? false
      accept [:state, :evals]

      change set_attribute(:live_at, &DateTime.utc_now/0),
        where: [attribute_equals(:state, :live)]

      change set_attribute(:replaced_at, &DateTime.utc_now/0),
        where: [attribute_equals(:state, :replaced)]
    end
  end

  policies do
    policy action([:write, :set_state, :discard]) do
      authorize_if accessing_from(MishkaAutomation.Skill, :versions)
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if expr(is_nil(site_id) or site_id == ^actor(:site_id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :number, :integer do
      allow_nil? false
      public? true
      constraints min: 1
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :draft
      constraints one_of: [:draft, :live, :replaced]

      description "A draft, the live one, or replaced by a newer live one (kept so one can go back)."
    end

    attribute :description, :string do
      allow_nil? false
      public? true
      constraints max_length: 1024
      description "Its SKILL.md's description: when it applies."
    end

    attribute :note, :string do
      public? true
      constraints max_length: 120
      description "What changed."
    end

    attribute :live_at, :utc_datetime_usec do
      public? true
      description "When it went live."
    end

    attribute :replaced_at, :utc_datetime_usec do
      public? true
      description "When a newer version took its place."
    end

    attribute :copy_of, :integer do
      public? true
      constraints min: 1
      description "The number of the older version it is a copy of, when someone went back to it."
    end

    attribute :evals, :map do
      public? true

      description "What the examples of the workflows that use the skill said as it went live: `said`, counts, and the reason of who made it live anyway (`MishkaAutomation.Evals.OnSkill.kept/2`)."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
    end

    belongs_to :skill, MishkaAutomation.Skill do
      allow_nil? false
      public? true
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      read_action :related
      public? true
      description "Who wrote it."
    end

    has_many :files, MishkaAutomation.SkillFile do
      public? true
      destination_attribute :version_id
      sort path: :asc
    end
  end

  identities do
    identity :one_number, [:skill_id, :number], all_tenants?: true
    identity :one_live, [:skill_id], where: expr(state == :live), all_tenants?: true
  end
end
