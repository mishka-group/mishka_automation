# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skill do
  @moduledoc """
  A skill (#262): a folder with a `SKILL.md`, reusable instructions an AI step names in its
  `skills` setting (`MishkaAutomation.Skills`). One belongs to a site, or is global: no
  `site_id`, read by every site next to its own and written by a master only.

    * `slug` is its folder's name and its `SKILL.md`'s `name`, one a site with its global skills
      and the plugins' (`MishkaAutomation.Skills.free?/2`); `title` what the Library calls it;
      `summary` its `SKILL.md`'s description, when it applies; `category` the Library's filter,
      the value of one of the site's categories (`MishkaAutomation.Skills.Categories`, #435).
    * Its versions are `MishkaAutomation.SkillVersion`, each with its files
      (`MishkaAutomation.SkillFile`). A new skill and a new version are drafts (`:create`,
      `:new_version`); `:go_live` makes one live in one action, and the live one before it
      replaced. `live_version` is the live one's number (nil while it has none), the one a step
      sends.
    * Before it goes live the examples of the workflows that use it try it
      (`MishkaAutomation.Evals.OnSkill`): what they did not check goes live only with `unchecked`,
      what they stop only with the reason (`anyway`) of the site's owner or a master.
    * One draft waits at most: `:new_version` writes over the one that waits, `:discard_draft`
      drops it. `:go_back` makes a copy of a replaced version live as a new version, so nothing of
      a skill's history is rewritten.
    * `:turn_off` keeps every step from loading it, with why and who, until `:turn_on`: a step that
      names it goes on without its rules (`MishkaAutomation.Skills.live/3`).
    * `who` says which workflows may start to use it (`MishkaAutomation.Skills.Access`): every one
      (`:site`), those of some projects (`:projects`, `project_ids`) or those of one person
      (`:owner`). It changes at once, and a workflow that uses it already goes on.
    * `:destroy` removes a skill no workflow names, with its versions and files
      (`MishkaAutomation.Resources.Validations.SkillUnused`); the uses its runs kept stay with the
      runs.

  A person holding the Library (`admin:dashboard:automation:library`) writes the skills of their
  site; a master those of any site and the global ones (`master_*`, ADR 0027). Whoever reads
  workflows or the Library reads them. Every write is announced on
  `automation:skill:[<site_id>:]created|updated|destroyed`.

  The Library's cards read `:library` and the use counts (`MishkaAutomation.Skills.library/2`),
  a name's check `:taken`, and the removal of a category moves its skills with `:sort`: all three the
  system's own.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaAutomation.Resources.Validations.{ConnectionUsers, SkillUnused}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Preparations.SiteWithGlobals
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:library", "admin:api:automation:library"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @writers
  @system [:library, :taken, :sort]

  postgres do
    table "mishka_automation_skills"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :off_by, on_delete: :nilify
      reference :owner, on_delete: :nilify
    end

    custom_indexes do
      index [:off_by_id], where: "off_by_id IS NOT NULL", all_tenants?: true
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The skills of the person's own site, without the global ones."
      primary? true
      pagination keyset?: true, required?: false
    end

    read :for_site do
      description "The skills of the site with the global ones every site shares, by name."
      multitenancy :bypass

      argument :site_id, :uuid,
        allow_nil?: true,
        description:
          "Another site, read only by a person who runs every site; nil is the person's own."

      prepare SiteWithGlobals
      prepare build(sort: [slug: :asc])
      pagination keyset?: true, required?: false
    end

    read :library do
      description "The Library's skills of a site and the global ones (every site's for a master), with their live files and tokens: the system's own."
      multitenancy :bypass
      argument :site_id, :uuid, allow_nil?: true
      argument :q, :string, allow_nil?: true, description: "Words its name, title or text holds."
      argument :category, :string, allow_nil?: true, description: "The value of its category."

      argument :named, {:array, :string},
        default: [],
        description: "The values of the categories whose name holds the words `q`."

      prepare MishkaAutomation.Resources.Preparations.SkillLibrary
    end

    read :taken do
      description "The skills that hold a name a new skill of a site (nil: a global one) would take: the system's own."
      multitenancy :bypass
      argument :slug, :string, allow_nil?: false
      argument :site_id, :uuid, allow_nil?: true

      filter expr(
               slug == ^arg(:slug) and
                 (is_nil(^arg(:site_id)) or is_nil(site_id) or site_id == ^arg(:site_id))
             )
    end

    create :create do
      description "Adds a skill to the person's own site from its folder's files, as a draft (version 1). Its name and when it applies come from SKILL.md."
      primary? true
      accept [:title, :category, :who, :project_ids]
      argument :files, {:array, :map}, allow_nil?: false

      argument :new_category, :string,
        description: "A category to add and put the skill in; one with this name is used."

      validate {TenantContext, require_master: false}
      validate ConnectionUsers
      change Changes.SkillKeptFor
      change Changes.SkillInCategory
      change Changes.SkillFolder
    end

    create :master_create do
      description "Adds a skill to the site site_id, or a global one every site reads when site_id is nil: a master."
      accept [:site_id, :title, :category, :who, :project_ids]
      argument :files, {:array, :map}, allow_nil?: false

      argument :new_category, :string,
        description: "A category to add and put the skill in; one with this name is used."

      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ConnectionUsers
      change Changes.SkillKeptFor
      change Changes.SkillInCategory
      change Changes.SkillFolder
    end

    update :new_version do
      description "Adds a new version of a skill of the person's own site from its folder's files, as a draft; the live one keeps working."
      require_atomic? false
      accept [:title, :category, :who, :project_ids]
      argument :files, {:array, :map}, allow_nil?: false

      argument :note, :string,
        constraints: [max_length: 120],
        description: "What changed, at most 120 characters."

      argument :opened, :uuid,
        description:
          "The id of the version this one was written from: refused when a newer one was saved since, and needed to write over a draft that waits."

      argument :new_category, :string,
        description: "A category to add and put the skill in; one with this name is used."

      validate {TenantContext, require_master: false}
      validate ConnectionUsers
      change Changes.SkillKeptFor
      change Changes.SkillInCategory
      change Changes.SkillFolder
    end

    update :master_new_version do
      description "Adds a new version of a skill of any site or a global one, as a draft: a master."
      require_atomic? false
      accept [:title, :category, :who, :project_ids]
      multitenancy :bypass
      argument :files, {:array, :map}, allow_nil?: false
      argument :note, :string, constraints: [max_length: 120]
      argument :opened, :uuid

      argument :new_category, :string,
        description: "A category to add and put the skill in; one with this name is used."

      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ConnectionUsers
      change Changes.SkillKeptFor
      change Changes.SkillInCategory
      change Changes.SkillFolder
    end

    update :sort do
      description "Puts a skill in another category when its own is removed (`MishkaAutomation.SkillCategory`): the system's own."
      accept [:category]
    end

    update :go_live do
      description "Makes one version of a skill of the person's own site live, and the live one before it replaced, once the examples of the workflows that use it say yes."
      require_atomic? false
      accept []
      argument :number, :integer, allow_nil?: false, constraints: [min: 1]

      argument :unchecked, :boolean,
        default: false,
        description:
          "Make it live although the examples of the workflows that use it did not check it."

      argument :anyway, :string,
        constraints: [max_length: 300],
        description:
          "Why it goes live although the examples stop it: the site's owner or a master alone."

      validate {TenantContext, require_master: false}
      change Changes.SkillGoLive
    end

    update :master_go_live do
      description "Makes one version of a skill of any site or a global one live: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      argument :number, :integer, allow_nil?: false, constraints: [min: 1]
      argument :unchecked, :boolean, default: false
      argument :anyway, :string, constraints: [max_length: 300]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.SkillGoLive
    end

    update :go_back do
      description "Makes a copy of a replaced version of a skill of the person's own site live, as a new version: nothing is deleted."
      require_atomic? false
      accept []
      argument :number, :integer, allow_nil?: false, constraints: [min: 1]

      argument :reason, :string,
        allow_nil?: false,
        constraints: [max_length: 120],
        description: "Why, at most 120 characters: what the new version says changed."

      validate {TenantContext, require_master: false}
      change Changes.SkillGoBack
    end

    update :master_go_back do
      description "Makes a copy of a replaced version of a skill of any site or a global one live, as a new version: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      argument :number, :integer, allow_nil?: false, constraints: [min: 1]
      argument :reason, :string, allow_nil?: false, constraints: [max_length: 120]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.SkillGoBack
    end

    update :discard_draft do
      description "Drops the draft that waits on a skill of the person's own site; its live version is not touched."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change Changes.SkillDraftDiscarded
    end

    update :master_discard_draft do
      description "Drops the draft that waits on a skill of any site or a global one: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.SkillDraftDiscarded
    end

    update :turn_off do
      description "Keeps every step from loading a skill of the person's own site until it is on again: a step that names it goes on without its rules."
      require_atomic? false
      accept [:off_reason]
      validate present(:off_reason)
      validate {TenantContext, require_master: false}
      change set_attribute(:off_at, &DateTime.utc_now/0)
      change relate_actor(:off_by, allow_nil?: true)
    end

    update :master_turn_off do
      description "Keeps every step from loading a skill of any site or a global one: a master."
      require_atomic? false
      accept [:off_reason]
      multitenancy :bypass
      validate present(:off_reason)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:off_at, &DateTime.utc_now/0)
      change relate_actor(:off_by, allow_nil?: true)
    end

    update :turn_on do
      description "Lets the steps that name a skill of the person's own site load it again."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change set_attribute(:off_at, nil)
      change set_attribute(:off_reason, nil)
      change set_attribute(:off_by_id, nil)
    end

    update :master_turn_on do
      description "Lets the steps that name a skill of any site or a global one load it again: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:off_at, nil)
      change set_attribute(:off_reason, nil)
      change set_attribute(:off_by_id, nil)
    end

    destroy :destroy do
      description "Removes a skill of the person's own site no workflow names, with its versions and files."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate SkillUnused
    end

    destroy :master_destroy do
      description "Removes a skill of any site or a global one no workflow names: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate SkillUnused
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
      authorize_if expr(is_nil(site_id) or site_id == ^actor(:site_id))
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if Master
      authorize_if expr(not is_nil(site_id) and site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:skill"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :slug, :string do
      allow_nil? false
      public? true
      constraints max_length: 40
      description "Its folder's name and its SKILL.md's name; a step names it in its skills."
    end

    attribute :title, :string do
      allow_nil? false
      public? true
      constraints max_length: 50
      description "What the Library and the builder call it."
    end

    attribute :summary, :string do
      allow_nil? false
      public? true
      constraints max_length: 1024
      description "Its SKILL.md's description: when it applies."
    end

    attribute :category, :string do
      allow_nil? false
      public? true
      default "writing"
      constraints max_length: 200

      description "The value or the name of one of the site's categories: writing, engineering, support, or one it added."
    end

    attribute :live_version, :integer do
      public? true
      constraints min: 1

      description "The number of its live version, the one a step sends; nil while only a draft exists."
    end

    attribute :who, :atom do
      allow_nil? false
      public? true
      default :site
      constraints one_of: [:site, :projects, :owner]

      description "Which workflows may start to use it: every one of the site, those of `project_ids`, or those `owner` owns. One that uses it already goes on."
    end

    attribute :project_ids, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      description "The projects whose workflows may use it, when `who` is `:projects`."
    end

    attribute :off_at, :utc_datetime_usec do
      public? true
      description "When it was turned off; nil while its steps load it."
    end

    attribute :off_reason, :string do
      public? true
      constraints max_length: 300
      description "Why it is off."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
      description "Its site; nil for a global skill every site reads."
    end

    belongs_to :off_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      read_action :related
      public? true
      description "Who turned it off."
    end

    belongs_to :owner, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      read_action :related
      public? true
      description "The person \"Only me\" names: who kept it for their own workflows."
    end

    has_many :versions, MishkaAutomation.SkillVersion do
      public? true
      sort number: :desc
    end

    has_one :live, MishkaAutomation.SkillVersion do
      public? true
      from_many? true
      filter expr(state == :live)
      description "Its live version, the one a step sends."
    end

    has_many :uses, MishkaAutomation.SkillUse do
      public? true
    end
  end

  calculations do
    calculate :site_name, :string, expr(site.name) do
      public? true
      description "Its site's name, read in the skill's own query; nil for a global one."
    end
  end

  # A global skill's versions and files carry no site, so its numbers are read past the site's.
  aggregates do
    count :files_count, [:live, :files] do
      public? true
      multitenancy :bypass
      description "The files of its live version."
    end

    sum :tokens, [:live, :files], :tokens do
      public? true
      multitenancy :bypass
      description "Its live version's size in tokens when all of it is loaded."
    end

    sum :call_tokens, [:live, :files], :tokens do
      public? true
      multitenancy :bypass
      filter expr(path == "SKILL.md")

      description "What it adds to each call of a step that names it, in tokens: its live version's SKILL.md."
    end

    max :last_version, :versions, :number do
      public? true
      multitenancy :bypass
      description "The number of its newest version, a draft or not."
    end

    max :draft_version, :versions, :number do
      public? true
      multitenancy :bypass
      filter expr(state == :draft)
      description "The number of the draft that waits; nil with none."
    end

    count :versions_count, :versions do
      public? true
      multitenancy :bypass
    end
  end

  identities do
    identity :one_name, [:slug] do
      nils_distinct? false
      message "A skill with this folder name exists."
    end
  end

  @doc "The permission names that read skills, on both surfaces: who writes them or builds workflows with them."
  @spec readers() :: [String.t()]
  def readers, do: @readers
end
