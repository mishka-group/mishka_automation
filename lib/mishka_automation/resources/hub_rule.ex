# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubRule do
  @moduledoc """
  A rule of the MCP hub a person keeps (#193, ADR 0023): one row a rule, for one site or, with no
  site, for every site (All sites', the master lock), or for one MCP the site made (`mcp_id`,
  `MishkaAutomation.HubMcp`) or one key or sign-in (`client_id`, `MishkaAutomation.HubClient`).
  The rule itself is `rule`, the map `MishkaAutomation.Hub.Rule.kept/1` writes (its id is the
  row's id); `tool`, `cap` and `line` sit beside it for search and sort.

  A row's **scope** is where it holds: `{:mcp, id}` or `{:key, id}` for a rule of one MCP or one
  key (its `site_id` is the row's site), else its `site_id` (nil for All sites). An MCP or a key
  removed for good takes its rules with it.

  It is written only through `MishkaAutomation.ToolChange :rule` (`MishkaAutomation.Hub.Rules`'s
  `add/3`, `change/4` and `remove/4`, by `MishkaAutomation.Resources.Changes.HubRuleChanged`),
  in the line's own transaction, so a rule and its line of the activity log are kept together:
  every write action here is the system's (`authorize?: false`) and refused to anyone else.

  Taking a rule away is soft (`AshArchival`): its row keeps `archived_at` and every read but
  `:archived` leaves it out, so the hub's rules table (`MishkaAutomation.HubSiteRule`) can list
  it under Taken away and put it back. The door never reads this table on a call: `MishkaAutomation.Hub.Rules.Kept` keeps each
  scope's rules in memory and reads it again only after a change.

  ## Reads

    * `:archived`: the rules of the request's site and All sites' that were taken away, the
      last first; with `mcp_id` or `client_id`, that row's only.
    * `:master_of_sites`: every site's own rules with their sites, for a master on All sites.
    * `:kept` and `:every_kept`: one scope's live rules (`site_id`, or `mcp_id` or `client_id`
      for one row's), or every scope's, by the system, for the memory.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshArchival.Resource]

  alias MishkaAutomation.Resources.Preparations.{HubRuleOwner, HubRuleScope}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @area [
    "admin:dashboard:automation:hub",
    "admin:api:automation:hub",
    "admin:dashboard:automation:hub:manage",
    "admin:api:automation:hub:manage"
  ]
  @caps [:ask, :read_only, :person, :never]

  postgres do
    table "mishka_automation_hub_rules"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :made_by, on_delete: :nilify
      reference :mcp, on_delete: :delete
      reference :client, on_delete: :delete
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:mcp_id], where: "mcp_id IS NOT NULL", all_tenants?: true
      index [:client_id], where: "client_id IS NOT NULL", all_tenants?: true
      index [:made_by_id], where: "made_by_id IS NOT NULL", all_tenants?: true
    end
  end

  archive do
    exclude_read_actions([:archived, :master_of_sites, :master_get])
    exclude_destroy_actions([:forget])
  end

  actions do
    read :read do
      description "The kept rules of the actor's site and All sites', live ones only."
      primary? true
    end

    read :kept do
      description "One scope's live rules (`site_id`, nil for All sites; or one row's, `mcp_id` or `client_id`), by the system, for `MishkaAutomation.Hub.Rules.Kept`."
      multitenancy :bypass
      argument :site_id, :uuid
      argument :mcp_id, :uuid
      argument :client_id, :uuid
      prepare {HubRuleOwner, site?: true}
      prepare build(sort: [inserted_at: :asc, id: :asc])
    end

    read :every_kept do
      description "Every scope's live rules at once, by the system: the first read of `MishkaAutomation.Hub.Rules.Kept` on a node."
      multitenancy :bypass
      prepare build(sort: [inserted_at: :asc, id: :asc])
    end

    read :master_of_sites do
      description "Every site's own rules (none of an MCP or a key), the newest first, with their sites: a master on All sites. `gone` reads those taken away."
      multitenancy :bypass
      argument :gone, :boolean, allow_nil?: false, default: false
      validate {TenantContext, require_master: true}

      filter expr(
               not is_nil(site_id) and is_nil(mcp_id) and is_nil(client_id) and
                 is_nil(archived_at) == not (^arg(:gone))
             )

      prepare build(sort: [inserted_at: :desc, id: :desc], load: [:site])

      pagination offset?: true, countable: true, required?: false, default_limit: 20
    end

    read :master_get do
      description "One rule of any site by id, a live one or one taken away: a master on All sites."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    read :archived do
      description "The site's rules taken away (one MCP's or key's with `mcp_id` or `client_id`), the last first."
      multitenancy :bypass
      argument :mcp_id, :uuid
      argument :client_id, :uuid
      filter expr(not is_nil(archived_at))
      validate {TenantContext, require_master: false}
      prepare HubRuleScope
      prepare HubRuleOwner
      prepare build(sort: [archived_at: :desc, id: :desc], load: [:site])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    create :keep do
      description "Keeps a rule: the system's, in a line of `MishkaAutomation.ToolChange :rule`."
      accept [:id, :site_id, :mcp_id, :client_id, :rule, :tool, :cap, :line, :made_by_id]
      multitenancy :bypass
    end

    update :rewrite do
      description "Changes what a kept rule does and its line: the system's."
      accept [:rule, :cap, :line]
      require_atomic? false
    end

    update :put_back do
      description "Puts a rule taken away back: the system's."
      accept []
      require_atomic? false
      change set_attribute(:archived_at, nil)
      atomic_upgrade_with :archived
    end

    destroy :take_away do
      description "Takes a rule away softly: the system's; the line keeps why."
      primary? true
      require_atomic? false
    end

    destroy :forget do
      description "Removes a rule for good: the system's (a site removed takes its rules with it)."
      require_atomic? false
    end
  end

  policies do
    policy action([:kept, :every_kept]) do
      forbid_if always()
    end

    policy action([:keep, :rewrite, :put_back, :take_away, :forget]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @area}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id) or is_nil(site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:hub_rules_rows"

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
    uuid_primary_key :id, writable?: true

    attribute :rule, :map do
      allow_nil? false
      public? true
      description "The rule as `MishkaAutomation.Hub.Rule.kept/1` writes it, without its id."
    end

    attribute :tool, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "The tool, prefix or `*` it covers."
    end

    attribute :cap, :atom do
      allow_nil? false
      public? true
      constraints one_of: @caps
      description "What it does: `ask`, `read_only`, `person` or `never`."
    end

    attribute :line, :string do
      public? true
      constraints max_length: 300
      description "What a person does, for a rule of `person`; the table searches it."
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      attribute_writable? true
      public? true
    end

    belongs_to :made_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      attribute_writable? true
      public? true
    end

    belongs_to :mcp, MishkaAutomation.HubMcp do
      attribute_writable? true
      public? true
      description "The MCP whose rule it is, for a rule of one MCP."
    end

    belongs_to :client, MishkaAutomation.HubClient do
      attribute_writable? true
      public? true
      description "The key or sign-in whose rule it is, for a rule of one key."
    end
  end
end
