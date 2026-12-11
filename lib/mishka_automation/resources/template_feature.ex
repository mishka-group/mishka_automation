# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TemplateFeature do
  @moduledoc """
  A template featured on one site, or no longer: one row per site and template key
  (`MishkaAutomation.Template`), a template of code or a saved one (`saved.<id>`), with who
  featured it and when. Everyone on a featured template's site sees it featured: a mark on its
  card on the Templates page, and first under "Featured" in the "New workflow" form's
  "From a template" (`MishkaAutomationWeb.Pickers.start_templates/2`).

  `:feature` and `:unfeature` both write the one row of the key (an upsert on `:one_per_key`), so
  turning it on again is the same action, and who featured it stays on the row. `:featured` reads
  a site's featured ones, the newest featured first.

  The person who may change the site's templates features them: a person of the site holding the
  templates area (`admin:dashboard:automation:template`), on their own site (`:feature`,
  `:unfeature`), or a master on any site (`:master_feature`, `:master_unfeature`, the site in
  `site_id`); whoever reads templates or workflows reads them. A site user reads and writes only
  their own site's.

  Every change, a site's or a master's, is broadcast on the site's template topic,
  `automation:template:<site>:changed` (`MishkaAutomation.Topics.templates/1`,
  `Ash.Notifier.PubSub`), as a saved template's are, so an open gallery and an open "New workflow"
  form show it without a reload; a master on All sites follows every site's.

  ## Telemetry

    * `[:mishka_cms, :automation_templates, :featured]` after a template was featured or no longer,
      with the measurement `:count` and the metadata `:id`, `:site_id` and `:action` (`:feature`
      or `:unfeature`) (`MishkaAutomation.Resources.Changes.TemplateEvent`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Changes.TemplateEvent
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @write ["admin:dashboard:automation:template", "admin:api:automation:template"]
  @read @write ++ ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  postgres do
    table "mishka_automation_template_features"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :featured_by, on_delete: :nilify
    end

    custom_indexes do
      index [:featured_by_id], where: "featured_by_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    read :featured do
      description "The templates featured on the site, the newest featured first."
      filter expr(featured == true)
      prepare build(sort: [featured_at: :desc])
    end

    create :feature do
      description "Features a template on the person's own site."
      upsert? true
      upsert_identity :one_per_key
      upsert_fields [:featured, :featured_at, :featured_by_id, :updated_at]
      accept [:key]

      validate {TenantContext, require_master: false}
      change set_attribute(:featured, true)
      change set_attribute(:featured_at, &DateTime.utc_now/0)
      change relate_actor(:featured_by, allow_nil?: true)
      change {TemplateEvent, event: :featured}
    end

    create :master_feature do
      description "Features a template on the site `site_id`: a master."
      upsert? true
      upsert_identity :one_per_key
      upsert_fields [:featured, :featured_at, :featured_by_id, :updated_at]
      accept [:key, :site_id]

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:featured, true)
      change set_attribute(:featured_at, &DateTime.utc_now/0)
      change relate_actor(:featured_by, allow_nil?: true)
      change {TemplateEvent, event: :featured}
    end

    create :unfeature do
      description "Takes a template off the person's own site's featured ones; who featured it is kept."
      upsert? true
      upsert_identity :one_per_key
      upsert_fields [:featured, :updated_at]
      accept [:key]

      validate {TenantContext, require_master: false}
      change set_attribute(:featured, false)
      change {TemplateEvent, event: :featured}
    end

    create :master_unfeature do
      description "Takes a template off the featured ones of the site `site_id`: a master."
      upsert? true
      upsert_identity :one_per_key
      upsert_fields [:featured, :updated_at]
      accept [:key, :site_id]

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:featured, false)
      change {TemplateEvent, event: :featured}
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @read}
    end

    policy action_type(:create) do
      authorize_if {AccessPermissions, permissions: @write}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:template"

    publish_all :create, [:site_id, "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :key, :string do
      allow_nil? false
      public? true
      constraints max_length: 200, min_length: 1
      description "The template's key (`MishkaAutomation.Template`), installed or not."
    end

    attribute :featured, :boolean do
      allow_nil? false
      public? true
      default true
    end

    attribute :featured_at, :utc_datetime_usec do
      public? true
      description "When it was last featured; the order of the site's featured ones."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      allow_nil? false
      public? true
    end

    belongs_to :featured_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who last featured it."
    end
  end

  identities do
    identity :one_per_key, [:site_id, :key]
  end
end
