# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SkillCategory do
  @moduledoc """
  A category a site added for its skills (#435), beside Writing, Engineering and Support; one with no
  `site_id` is a master's, for every site. `MishkaAutomation.Skills.Categories` reads them with the
  shipped ones and the plugins', in the site's order (`MishkaAutomation.SkillCategoryOrder`).

    * Whoever writes skills (`admin:dashboard:automation:library`) adds, renames and removes the
      ones of their site, a master those of any site and of every site (`master_*`, ADR 0027).
    * A name is free once in a list, its case and spaces aside
      (`MishkaAutomation.Skills.Categories.free/2`); `key` holds it, so two people who add one name
      at the same moment get one category and a sentence.
    * A skill keeps the row's id, so `:rename` touches no skill.
    * `:destroy` takes `move_to`, where its skills go, and refuses without it while it holds one. The
      skills move and the row goes in one transaction, with the row locked: a skill saved into it at
      that moment moves along, or its save is refused with the categories there are
      (`MishkaAutomation.Resources.Changes.SkillInCategory`).

  Its gervaz form is the name alone, in the Library's Manage categories
  (`MishkaAutomationWeb.Library.CategoryWindow`): it writes for the person's own site, and a master's
  on All sites for every site.

  Each write is announced on `automation:skill_category:[<site_id>:]changed`.

  ## Telemetry

    * `[:mishka_cms, :automation_skill_category, :changed]` after one was added, renamed or removed,
      with the measurement `:skills`, how many it moved, and the metadata `:site_id` and `:act`
      (`:create`, `:update` or `:destroy`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaAutomation.Skill
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Preparations.SiteWithGlobals
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:library", "admin:api:automation:library"]

  postgres do
    table "mishka_automation_skill_categories"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :skill_category
      end

      source do
        actions do
          create {:master_create, :create}
          update {:master_rename, :rename}
          read :read
        end
      end

      fields do
        field :name, :text do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Customer care") end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Add the category") end
          loading_label fn -> dgettext("mishka_gervaz", "Adding…") end
        end

        update do
          label fn -> dgettext("mishka_gervaz", "Save the name") end
          loading_label fn -> dgettext("mishka_gervaz", "Saving…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The categories the person's own site added, without the ones for every site."
      primary? true
      pagination keyset?: true, required?: false
    end

    read :for_site do
      description "The categories a skill of the site may be put in, in the Library's order: Automation's own, those for every site, the site's and the plugins', without the hidden ones. `name` is what a skill's `category` takes; only an added one has an `id`."
      multitenancy :bypass

      argument :site_id, :uuid,
        allow_nil?: true,
        description:
          "Another site, read only by a person who runs every site; nil is the person's own."

      prepare {SiteWithGlobals, fallback: :globals}
      prepare MishkaAutomation.Resources.Preparations.SkillCategoryList
    end

    create :create do
      description "Adds a category for the skills of the person's own site. Its name is new to the site, its case and spaces aside."
      primary? true
      accept [:name]
      validate {TenantContext, require_master: false}
      change Changes.SkillCategoryNamed
      change Changes.SkillCategoryChanged
    end

    create :master_create do
      description "Adds a category for the skills of the site site_id, or of every site when site_id is nil: a master."
      accept [:site_id, :name]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.SkillCategoryNamed
      change Changes.SkillCategoryChanged
    end

    update :rename do
      description "Renames a category the person's own site added; its skills stay in it."
      primary? true
      require_atomic? false
      accept [:name]
      validate {TenantContext, require_master: false}
      change Changes.SkillCategoryNamed
      change Changes.SkillCategoryChanged
    end

    update :master_rename do
      description "Renames a category of any site or one for every site: a master."
      require_atomic? false
      accept [:name]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.SkillCategoryNamed
      change Changes.SkillCategoryChanged
    end

    destroy :destroy do
      description "Removes a category the person's own site added, and moves its skills to `move_to` in the same step."
      primary? true
      require_atomic? false

      argument :move_to, :string,
        description:
          "The name or the value of the category its skills go to; needed while it holds one."

      validate {TenantContext, require_master: false}
      change Changes.SkillCategoryEmptied
      change Changes.SkillCategoryChanged
    end

    destroy :master_destroy do
      description "Removes a category of any site or one for every site, and moves its skills to `move_to`: a master."
      require_atomic? false
      multitenancy :bypass
      argument :move_to, :string
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.SkillCategoryEmptied
      change Changes.SkillCategoryChanged
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: Skill.readers()}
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
    prefix "automation:skill_category"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
    publish_all :destroy, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
      description "What the Library calls it."
    end

    attribute :key, :string do
      allow_nil? false
      description "Its name in small letters without a space: what makes two names one."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
      description "Its site; nil for one every site has."
    end
  end

  identities do
    identity :one_name, [:key] do
      nils_distinct? false
      message "This name is taken: somebody added it just now."
    end
  end

  @doc "The permission names that write a site's categories, those that write its skills."
  @spec writers() :: [String.t()]
  def writers, do: @writers
end
