# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GuardWriter do
  @moduledoc """
  A writer a person of the site knows at one of its doors (#392, `MishkaAutomation.Guard.Known`): the day's number for known
  writers holds for them (`MishkaAutomation.Guard.Limits`). Their words are still read as anybody's from outside.

  `writer` is the hash they are counted under. `name` is what a person typed or the picked person's own name, and is shown
  on the list alone. At a CMS event the writer is a person of the site (`user_id`). At a webhook it is what its
  field "Who wrote it is in" holds, typed as the other system writes it, and only a signed or trusted webhook may
  have any, since a name anybody can write in a call proves nobody.

  Who may publish the workflow adds and takes away, by hand: no run and no agent does. Live on `automation:guard_writer`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.GuardWriterAdmin]

  alias MishkaAutomation.Resources.Changes.KnownWriter
  alias MishkaAutomation.Resources.Checks.{InRun, Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  postgres do
    table "mishka_automation_guard_writers"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :trigger, on_delete: :delete
      reference :user, on_delete: :delete
      reference :added_by, on_delete: :nilify
    end

    custom_indexes do
      index [:workflow_id], all_tenants?: true
      index [:user_id], where: "user_id IS NOT NULL", all_tenants?: true
      index [:added_by_id], where: "added_by_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "One writer a person knows at a door of the site."
      primary? true
    end

    create :add do
      description "A writer of a door of the person's site is known from now on: a person of the site, or the name a signed webhook brings."
      accept [:trigger_id, :user_id, :name]
      allow_nil_input [:name]
      validate {TenantContext, require_master: false}
      change KnownWriter
      change relate_actor(:added_by, allow_nil?: true)
    end

    create :master_add do
      description "A writer of a door of any site is known from now on: a master."
      accept [:site_id, :trigger_id, :user_id, :name]
      allow_nil_input [:name]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change KnownWriter
      change relate_actor(:added_by, allow_nil?: true)
    end

    destroy :remove do
      description "A writer of a door is not known any more."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      change KnownWriter
    end

    destroy :master_remove do
      description "A writer of a door is not known any more, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change KnownWriter
    end
  end

  policies do
    policy action_type([:create, :destroy]) do
      forbid_if InRun
      authorize_if always()
    end

    policy always() do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type([:read, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}
    end

    policy action_type([:create, :destroy]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher, through: [:workflow]}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:guard_writer"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :writer, :string do
      allow_nil? false
      constraints max_length: 80
      description "The hash they are counted under (`MishkaAutomation.Guard.Limits.writer/2`)."
    end

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "Their name, as the list shows it."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :workflow, MishkaAutomation.Workflow, allow_nil?: false, public?: true
    belongs_to :trigger, MishkaAutomation.Trigger, allow_nil?: false, public?: true

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "The person, at a door that knows accounts."
    end

    belongs_to :added_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  identities do
    identity :one_writer, [:trigger_id, :writer] do
      message "This writer is known already."
    end
  end
end
