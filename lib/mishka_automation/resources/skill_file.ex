# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SkillFile do
  @moduledoc """
  One file of a `MishkaAutomation.SkillVersion` (#262): its path inside the skill's folder, its
  kind (`instructions` for `SKILL.md`, `example`, `reference` or `script`,
  `MishkaAutomation.Skills.kind_of/1`), its text, its size in tokens, and when it loads:
  `always` for `SKILL.md` (in the stable prefix of every call of a step that names the skill),
  `when_asked` for the rest (read only when `SKILL.md` names its path and the model asks). A
  script is text the model may read; nothing runs it.

  Written only by its version's `:write`; read by whoever reads its skill. `:live` is the
  system's read of the live files of the skills an AI step names, with their skill's name, title
  and version number and whether the skill is off, and with those of the version that was live
  `at` a run's start, in one query (`MishkaAutomation.Skills.live/3`); `:of_versions` that of the
  versions a coding task keeps (`MishkaAutomation.Skills.kept/2`).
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
    table "mishka_automation_skill_files"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :version, on_delete: :delete
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:version_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    read :at_versions do
      description "The files of every version of the named skills of a site and the global ones: the system's own, for the trial of a draft."
      multitenancy :bypass
      argument :site_id, :uuid, allow_nil?: false
      argument :slugs, {:array, :string}, allow_nil?: false

      filter expr(
               version.skill.slug in ^arg(:slugs) and
                 (is_nil(site_id) or site_id == ^arg(:site_id))
             )

      prepare build(
                load: [:slug, :title, :skill_id, :version_number, :version_state, :off?],
                sort: [path: :asc]
              )
    end

    read :live do
      description "The live files of the named skills of a site and the global ones, with their skill's name: the system's own, for an AI step."
      multitenancy :bypass
      argument :site_id, :uuid, allow_nil?: false
      argument :slugs, {:array, :string}, allow_nil?: false

      argument :at, :utc_datetime_usec,
        description: "When the run that asks started: the version live then is read too."

      filter expr(
               (site_id == ^arg(:site_id) or is_nil(site_id)) and
                 version.skill.slug in ^arg(:slugs) and
                 (version.state == :live or
                    (version.live_at <= ^arg(:at) and version.replaced_at > ^arg(:at)))
             )

      prepare build(
                load: [:slug, :title, :skill_id, :version_number, :version_state, :off?],
                sort: [path: :asc]
              )
    end

    read :of_versions do
      description "The files of the named versions of a site's skills and the global ones, live or not: the system's own, for a coding task that keeps the versions it was made with."
      multitenancy :bypass
      argument :site_id, :uuid, allow_nil?: false
      argument :version_ids, {:array, :uuid}, allow_nil?: false

      filter expr(
               version_id in ^arg(:version_ids) and
                 (is_nil(site_id) or site_id == ^arg(:site_id))
             )

      prepare build(
                load: [:slug, :title, :skill_id, :version_number, :version_state, :off?],
                sort: [path: :asc]
              )
    end

    create :write do
      description "A file of a skill's version, written only by the version's own write."
      accept [:path, :kind, :text, :tokens]
      change set_attribute(:loads, :always), where: [attribute_equals(:path, "SKILL.md")]
    end
  end

  policies do
    bypass [action(:live), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:live, :at_versions, :of_versions]) do
      forbid_if always()
    end

    policy action(:write) do
      authorize_if accessing_from(MishkaAutomation.SkillVersion, :files)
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

    attribute :path, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "Its path inside the skill's folder; SKILL.md at the top."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:instructions, :example, :reference, :script]
      description "What it holds: the instructions (SKILL.md), an example, reference or a script."
    end

    attribute :text, :string do
      allow_nil? false
      public? true
      constraints max_length: 200_000, trim?: false, allow_empty?: true
    end

    attribute :tokens, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "Its size in tokens: one for every four bytes."
    end

    attribute :loads, :atom do
      allow_nil? false
      public? true
      default :when_asked
      constraints one_of: [:always, :when_asked]

      description "Always (SKILL.md, in the stable prefix) or when asked (SKILL.md names it and the model reads it)."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
    end

    belongs_to :version, MishkaAutomation.SkillVersion do
      allow_nil? false
      public? true
    end
  end

  calculations do
    calculate :slug, :string, expr(version.skill.slug) do
      public? true
      description "Its skill's name."
    end

    calculate :title, :string, expr(version.skill.title) do
      public? true
    end

    calculate :skill_id, :uuid, expr(version.skill_id) do
      public? true
    end

    calculate :version_number, :integer, expr(version.number) do
      public? true
    end

    calculate :version_state, :atom, expr(version.state) do
      public? true
    end

    calculate :off?, :boolean, expr(not is_nil(version.skill.off_at)) do
      public? true
      description "Whether its skill is turned off."
    end
  end

  identities do
    identity :one_path, [:version_id, :path], all_tenants?: true
  end
end
