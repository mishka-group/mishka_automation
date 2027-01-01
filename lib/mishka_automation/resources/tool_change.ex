# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ToolChange do
  @moduledoc """
  A change of what a tool of the Library may do on a site (#35, #64): its default policy set
  (`:policy`, from one of "On its own", "Asks first", "Never" to another) or the tool turned off
  or on (`:off`, `:on`), a person's word that an outside server's tool only reads
  (`:reads_confirmed`, ADR 0046) or that word taken back (`:reads_withdrawn`), or a rule of the MCP
  hub added or taken away (`:rule_added`, `:rule_removed`, #193: `tool` the rule's tool or prefix,
  `to` or `from` its cap), with who, when and why. One row is one line of the core's activity log
  (`MishkaAutomation.Activity.ToolChanges`).

  `:rule` keeps a hub rule of the site, of All sites for a master (the master lock), or of one MCP
  or key of the site (`mcp_id`, `client_id`, kept on the line so the activity log names the MCP or
  the key), as a row of `MishkaAutomation.HubRule` and its line in one transaction (`MishkaAutomation.Resources.Changes.HubRuleChanged`); it takes the hub's
  manage area. Taking a rule away loosens, so it needs a reason; a site's person never takes away All
  sites' rule.

  `:hub_open` keeps a line of an open MCP's (#188 stage 7, ADR 0024): an MCP opened to anyone
  (`:mcp_opened`, `tool` its `mcp:<key>`, written by `MishkaAutomation.Resources.Changes.HubMcpOpened`
  in the MCP's own transaction), and a master's change of the sites closed to MCPs without sign-in
  (`:closed_sites`, `from` and `to` the counts) or of their ceilings (`:open_limits`), written by
  `MishkaAutomation.Hub.OpenSwitch`. Only a master writes the last two.

  `:cards_ended` keeps a line of the waiting cards of an agent that ended because its person may use
  the hub no more (`tool` is `hub:cards`, `to` how many), written by
  `MishkaAutomation.Hub.AskedCard.person_gone/2`; nobody calls it.

  `:hub_group` turns a built-in MCP off or on for the site, or for every site by a master on All
  sites (`:group_off`, `:group_on`, `tool` its `mcp:<key>`, ADR 0028): it writes
  `automation.hub.group_off.<key>` (`MishkaAutomation.Hub.Settings.group_off?/2`) and keeps the
  line in one transaction (`MishkaAutomation.Resources.Changes.HubGroupSwitched`). It takes the
  hub's manage area; a site's person turns one off only on their own site, and never the group a
  site's new keys start on (`automation.hub.key_group`).

  `:client_live` keeps that a key or sign-in was let to change what is live without asking
  (`:live_alone`) or asks again (`:live_asks`, ADR 0098), written by
  `MishkaAutomation.HubClient :trust_live` in its own transaction.

  `:plugin_settings` keeps that the settings of a plugin of Automation were changed, the rule of the Autonomy
  levels among them (`tool` its `plugin:<package>`, `reason` what changed, "Runs at its level: 30 to 40."),
  written by `MishkaAutomation.Settings.StandIns.save_plugin_settings/4` with the settings themselves;
  nobody calls it.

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

  use Gettext, backend: MishkaCmsCore.Gettext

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
      reference :mcp, on_delete: :nilify
      reference :client, on_delete: :nilify
    end

    custom_indexes do
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:mcp_id], where: "mcp_id IS NOT NULL", all_tenants?: true
      index [:client_id], where: "client_id IS NOT NULL", all_tenants?: true
      index [:site_id], where: "site_id IS NOT NULL", all_tenants?: true
      index [:at], all_tenants?: true
    end
  end

  # What an agent may do through the MCP hub (#193): what a tool and an agent may do is a
  # person's choice.
  agent_rules do
    rule :record, :person, line: gettext_noop("Let a tool run alone")
    rule :rule, :person, line: gettext_noop("Change what agents may do")
    rule :hub_open, :person, line: gettext_noop("Open the hub to anyone")
    rule :hub_group, :person, line: gettext_noop("Turn a built-in MCP off or on")
    rule :client_live, :person, line: gettext_noop("Let an agent change what is live")
  end

  @doc "The permission names whose holders change what a tool may do on a site."
  @spec writers() :: [String.t()]
  def writers, do: @write

  @doc "The permission names whose holders manage the MCP hub of a site."
  @spec managers() :: [String.t()]
  def managers, do: @manage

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
      accept [:kind, :reason, :mcp_id, :client_id]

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
        description "The form's: what the rules do (for `:rule_changed`, what the rule does now)."
      end

      argument :line, :string do
        constraints max_length: 300
        description "The form's: what a person does, for `:person`."
      end

      argument :rule_id, :string do
        constraints max_length: 40

        description "The id of the kept rule to take away, change or put back, for `:rule_removed`, `:rule_changed`, `:rule_restored` and `:rule_deleted`."
      end

      validate one_of(:kind, [
                 :rule_added,
                 :rule_changed,
                 :rule_removed,
                 :rule_restored,
                 :rule_deleted
               ])

      change relate_actor(:by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.HubRuleChanged
    end

    create :hub_open do
      description "Keeps a line of an open MCP's: one opened to anyone, or a change on All sites of the sites opened to MCPs without sign-in or of their ceilings."
      accept [:tool, :kind, :from, :to, :reason]
      validate one_of(:kind, [:mcp_opened, :closed_sites, :open_limits])
      change relate_actor(:by, allow_nil?: true)
    end

    create :cards_ended do
      description "Keeps a line of the waiting cards of an agent that ended because the person it acts as may use the hub no more (`MishkaAutomation.Hub.AskedCard`)."
      accept [:to]
      change set_attribute(:tool, "hub:cards")
      change set_attribute(:kind, :cards_ended)
      change relate_actor(:by, allow_nil?: true)
    end

    create :closed_sites do
      description "Names the sites closed to MCPs without sign-in (every other site may have them), on All sites for every site, kept as one line of the activity log; a why is needed when a site is taken off."
      accept [:reason]
      argument :site_ids, {:array, :uuid}, allow_nil?: false, default: []
      change set_attribute(:tool, "hub:open")
      change set_attribute(:kind, :closed_sites)
      change relate_actor(:by, allow_nil?: true)
      change {MishkaAutomation.Resources.Changes.HubOpenSwitched, kind: :closed_sites}
    end

    create :hub_group do
      description "Turns a built-in MCP off or on for the site (every site on All sites), kept as one line of the activity log."
      accept [:reason]

      argument :group, :string do
        allow_nil? false
        constraints max_length: 80
        description "The key of the built-in MCP (`content`), a group in code."
      end

      argument :off, :boolean, allow_nil?: false, description: "Off (true) or on (false)."

      change relate_actor(:by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.HubGroupSwitched
    end

    create :client_live do
      description "Keeps that a key or sign-in may change what is live without asking, or asks again, as one line of the activity log. Only the switch itself writes it."
      accept [:kind, :client_id, :reason]
      validate one_of(:kind, [:live_alone, :live_asks])
      validate present(:client_id)
      change set_attribute(:tool, "hub:live")
      change relate_actor(:by, allow_nil?: true)
    end

    create :plugin_settings do
      description "Keeps that the settings of a plugin were changed, and what in them, as one line of the activity log (`MishkaAutomation.Settings.StandIns`)."
      accept [:tool, :reason]
      change set_attribute(:kind, :plugin_settings)
      change relate_actor(:by, allow_nil?: true)
    end

    create :open_limits do
      description "Sets the ceilings of the MCPs without sign-in (calls a minute), on All sites for every site, kept as one line of the activity log."
      accept [:reason]
      argument :limits, :map, allow_nil?: false
      change set_attribute(:tool, "hub:open")
      change set_attribute(:kind, :open_limits)
      change relate_actor(:by, allow_nil?: true)
      change {MishkaAutomation.Resources.Changes.HubOpenSwitched, kind: :open_limits}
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

    policy action([:cards_ended, :client_live, :plugin_settings]) do
      forbid_if always()
    end

    policy action([:hub_open, :closed_sites, :open_limits, :hub_group]) do
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action([:hub_open, :closed_sites, :open_limits]) do
      authorize_if actor_attribute_equals(:site_id, nil)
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

      constraints one_of: [
                    :policy,
                    :off,
                    :on,
                    :reads_confirmed,
                    :reads_withdrawn,
                    :rule_added,
                    :rule_changed,
                    :rule_removed,
                    :rule_restored,
                    :rule_deleted,
                    :mcp_opened,
                    :closed_sites,
                    :open_limits,
                    :group_off,
                    :group_on,
                    :cards_ended,
                    :live_alone,
                    :live_asks,
                    :plugin_settings
                  ]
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

    belongs_to :mcp, MishkaAutomation.HubMcp do
      public? true
      attribute_public? true
      sortable? false

      description "The MCP of the site whose own rules a `:rule` line changed; nil for the site's."
    end

    belongs_to :client, MishkaAutomation.HubClient do
      public? true
      attribute_public? true
      sortable? false

      description "The key or sign-in of the site whose own rules a `:rule` line changed, or that a `:client_live` line is about; nil for the site's."
    end
  end
end
