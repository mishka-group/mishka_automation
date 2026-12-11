# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ToolChange do
  @moduledoc """
  A change of what a tool of the Library may do on a site (#35, #64): its default policy set
  (`:policy`, from one of "On its own", "Asks first", "Never" to another) or the tool turned off
  or on (`:off`, `:on`), with who, when and why. One row is one line of the core's activity log
  (`MishkaAutomation.Activity.ToolChanges`).

  `:record` writes the change in the site's settings and keeps the line in one transaction
  (`MishkaAutomation.Settings.StandIns.tool_setting/3`,
  `MishkaAutomation.Resources.Changes.ToolChanged`): both are kept, or neither.
  A change that loosens the tool (a policy that lets it do more alone, or turning it on) needs a
  `reason`; a stricter one may leave it empty. `site_id` nil is a master's change on All sites.

  The Library writes it (`admin:dashboard:automation:library` or the settings area); a site's
  person writes only their own site's (`MishkaAutomation.Resources.Changes.ToolChanged` refuses
  another tenant, so the create's policy needs no filter).

  ## Telemetry

    * `[:mishka_cms, :automation_tool, :changed]` after a change was kept, with the metadata
      `:site_id`, `:tool`, `:kind`, `:from` and `:to`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @write [
    "admin:dashboard:automation:library",
    "admin:api:automation:library",
    "admin:dashboard:automation:settings",
    "admin:api:automation:settings"
  ]

  postgres do
    table "mishka_automation_tool_changes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:site_id], where: "site_id IS NOT NULL", all_tenants?: true
      index [:at], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "Changes what a tool may do on the site, and keeps the line with why."
      accept [:tool, :kind, :to, :reason]

      argument :subject, :map do
        allow_nil? false

        description "The tool as the Library reads it (`MishkaAutomation.Tools`), the one changed."
      end

      change relate_actor(:by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.ToolChanged
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @write}
    end

    policy action_type(:create) do
      authorize_if {AccessPermissions, permissions: @write}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :tool, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "The tool's name (`blog:blog_post:publish`)."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:policy, :off, :on]
    end

    attribute :from, :string do
      public? true
      constraints max_length: 20
      description "The policy before (`alone`, `ask`, `never`); nil for a switch."
    end

    attribute :to, :string do
      public? true
      constraints max_length: 20
      description "The policy after; nil for a switch, or for one that follows All sites again."
    end

    attribute :reason, :string do
      public? true
      constraints max_length: 500
      description "Why, as the person wrote it; needed when the change loosens the tool."
    end

    create_timestamp :at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      public? true
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end
  end
end
