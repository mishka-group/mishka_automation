# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SkillCategoryOrder do
  @moduledoc """
  How a site lists the categories of its skills (#435): `places`, their values in order, and
  `hidden`, the values the category field leaves out. One row a site, and one with no `site_id` that
  a master writes for every site that did not say. Shipped, added and plugin categories are
  arranged alike; a value that is gone is passed over (`MishkaAutomation.Skills.Categories`).

  `:save` writes only what it is given, the order or the hidden ones, so two people who do one each
  keep both; of two who change the same one the last press stands, and both pages show it at once.
  One category always stays shown.

  Announced on `automation:skill_category_order:[<site_id>:]changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaAutomation.Resources.Validations.SkillCategoryShown
  alias MishkaAutomation.{Skill, SkillCategory}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @values [max_length: 500, items: [max_length: 200]]

  postgres do
    table "mishka_automation_skill_category_orders"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Keeps the order of the site's skill categories, or which of them are hidden."
      upsert? true
      upsert_identity :one_a_site
      accept [:places, :hidden]
      validate {TenantContext, require_master: false}
      validate SkillCategoryShown
    end

    create :master_save do
      description "Keeps the order or the hidden skill categories of any site, or of every site that did not say: a master."
      upsert? true
      upsert_identity :one_a_site
      accept [:site_id, :places, :hidden]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate SkillCategoryShown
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

    policy action_type(:create) do
      authorize_if {AccessPermissions, permissions: SkillCategory.writers()}
    end

    policy action_type(:create) do
      authorize_if Master
      authorize_if expr(not is_nil(site_id) and site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:skill_category_order"

    publish_all :create, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :places, {:array, :string} do
      public? true
      constraints @values

      description "The categories' values in the order the Library shows them; nil follows every site's."
    end

    attribute :hidden, {:array, :string} do
      public? true
      constraints @values
      description "The values the category field leaves out; nil follows every site's."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
      description "Its site; nil for every site that did not say."
    end
  end

  identities do
    identity :one_a_site, [:site_id] do
      nils_distinct? false
    end
  end
end
