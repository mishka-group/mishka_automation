# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ToolChange do
  @moduledoc """
  A change of what a tool of the Library may do on a site (#35, #64): its default policy set
  (`:policy`, from one of "On its own", "Asks first", "Never" to another) or the tool turned off
  or on (`:off`, `:on`), or a rule of the MCP hub added or taken away (`:rule_added`,
  `:rule_removed`, #193: `tool` the rule's tool or prefix, `to` or `from` its cap), with who, when
  and why. One row is one line of the core's activity log
  (`MishkaAutomation.Activity.ToolChanges`).

  `:rule` keeps a hub rule of the site, or of All sites for a master (the master lock), in the
  setting `automation.hub.rules` (`MishkaAutomation.Hub.Rules.Kept`) and its line in one
  transaction (`MishkaAutomation.Resources.Changes.HubRuleChanged`); it takes the hub's manage
  area. Taking a rule away loosens, so it needs a reason; a site's person never takes away All
  sites' rule.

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
    authorizers: [Ash.Policy.Authorizer],
    extensions: [MishkaAutomation.Hub.AgentRules]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @manage ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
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

  # What an agent may do through the MCP hub (#193): what a tool and an agent may do is a
  # person's choice.
  agent_rules do
    rule :record, :person, line: "Let a tool run alone"
    rule :rule, :person, line: "Change what agents may do"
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

    create :rule do
      description "Adds a rule of the MCP hub for the site (or All sites), or takes one away, and keeps the line with why."
      accept [:kind, :reason]

      argument :rule, :map do
        description "The rule to add (`MishkaAutomation.Hub.Rule`'s fields), for `:rule_added`."
      end

      argument :tools, {:array, :string} do
        default []
        constraints max_length: 20
        description "The form's: the tools a rule is added for, one rule each, for `:rule_added`."
      end

      argument :every, :boolean do
        default false
        description "The form's: one rule for every tool instead of the picked ones."
      end

      argument :cap, :atom do
        constraints one_of: [:ask, :read_only, :person, :never]
        description "The form's: what the rules do."
      end

      argument :line, :string do
        constraints max_length: 300
        description "The form's: what a person does, for `:person`."
      end

      argument :rule_id, :string do
        constraints max_length: 40
        description "The id of the kept rule to take away, for `:rule_removed`."
      end

      validate one_of(:kind, [:rule_added, :rule_removed])
      change relate_actor(:by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.HubRuleChanged
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @write}
    end

    policy action(:record) do
      authorize_if {AccessPermissions, permissions: @write}
    end

    policy action(:rule) do
      authorize_if {AccessPermissions, permissions: @manage}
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
      constraints one_of: [:policy, :off, :on, :rule_added, :rule_removed]
    end

    attribute :from, :string do
      public? true
      constraints max_length: 20

      description "The policy before (`alone`, `ask`, `never`), or a removed rule's cap; nil for a switch."
    end

    attribute :to, :string do
      public? true
      constraints max_length: 20

      description "The policy after, or an added rule's cap; nil for a switch, or for one that follows All sites again."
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
