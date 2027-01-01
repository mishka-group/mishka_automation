# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubMcp do
  @moduledoc """
  An MCP an admin makes on the hub (#188, ADR 0022): a name, an address of its own,
  `https://<site host>/mcp/<key>`, the tools it holds, picked by name, and who may use it. One
  site each. A live row is a tool group of the hub like the ones in code
  (`MishkaAutomation.Hub.Group`, through `MishkaAutomation.Hooks.HubMadeGroups` on
  `"hub:groups"`), so the same door, catalogue, call log and OAuth scope serve it.

      MishkaAutomation.HubMcp
      |> Ash.Changeset.for_create(:add, %{key: "shop", name: "The shop",
           tools: ["shop.my_orders", "blog:blog_post:read", "outside:crm:find_contact"]},
           actor: admin, tenant: site.id)
      |> Ash.create()

    * `key`: small letters, digits, `_` and `-`, starting with a letter, with no `-` at the end
      or two together (`key_shape/0`), 40 at most: the address `/mcp/<key>`, the `group` of
      its keys and sign-ins, and the OAuth scope `mcp:<key>`. Never changed after it is made
      (agents keep the address in their config): a rename is a new MCP. It may not be the key or
      the address of a group in code (`all`, `content`, …), and one site has one MCP of a key
      (`MishkaAutomation.Resources.Validations.HubMcpKey`, `:unique_key`).
    * `name` (80 letters at most) and `summary`: what people read.
    * `tools`: the names of its hand-picked tools, up to 200
      (`MishkaAutomation.Resources.Validations.HubMcpTools`): the Library's, those of
      `"hub:tools"` and the site's outside servers' (`outside:<prefix>:<tool>`). A name that is
      gone later (an extension switched off, a server removed) is simply not offered; nothing
      fails.
    * `apps` and `tool_groups` (ADR 0035): whole extensions (`mishka_blog`, `mishka_cms_core`…)
      and whole tool groups (the `group` tag tools carry, `content`…): every tool of them, now
      and later, a tool an extension adds tomorrow too. "Blog, Document and Migration, not the
      runtime" is `apps: [:mishka_blog, :mishka_document, :mishka_cms_migration]`. At least one
      of `tools`, `apps`, `tool_groups` and `servers` is filled.
    * `servers` (ADR 0035): whole outside servers of its site, by id (`MishkaAutomation.HubServer`):
      every tool a server lists, a tool it lists later too. A server removed later stays here and
      offers nothing.
    * `excludes`: names or patterns (`runtime:*`, `blog:blog_post:permanent_destroy`) taken out
      of all four, so "the core without its runtime" is `apps: [:mishka_cms_core], excludes:
      ["runtime:*"]`.
    * `master_tools` (off unless set): whether `apps` and `tool_groups` bring in a master's tools
      (`open_to: :master`) too; only a master sets or changes it. A master's tool picked by name
      is held as before.
    * `reads_only` (on unless set): on a read-only MCP even a key that may change things gets no
      tool that changes.
    * its own rules for agents (#193, `MishkaAutomation.Hub.Rule`), each only a cap, are rows of
      `MishkaAutomation.HubRule` with its id (`MishkaAutomation.Hub.Rules.Row`), read from memory
      with the site's (`MishkaAutomation.Hub.Rules.Kept.of_row/1`); `reads_only` is read as one
      more. Removed for good, it takes them with it.
    * `access`: who may use it: `staff` (the default: a master, or anyone who holds something under
      `admin:dashboard`), `people` (only the people on its list, `MishkaAutomation.HubMcpPerson`,
      and a master) or `everyone` (every signed-in person of the site). Whoever it is, a call runs
      as that one person on that one site, with their permissions read again on every request; a
      person who is not staff stays under the site user rules (`MishkaAutomation.Hub.Auth`).
    * `paused_at`: a paused MCP answers `404` and keeps its keys; resumed, they work again.
    * `access: :open` (#188 stage 7, ADR 0024): anyone may call it, with no key and no sign-in,
      only on a site a master opened, only tools their extension opened to anyone, always read
      only, 50 tools at most, no list of people, within the master's ceilings
      (`MishkaAutomation.Resources.Validations.HubMcpOpen`). Opening it needs a `why`, revokes its
      keys and is one line of the activity log
      (`MishkaAutomation.Resources.Changes.HubMcpOpened`); `calls_a_minute` and
      `calls_a_minute_each` are its own limits (`MishkaAutomation.Hub.OpenLimits`). The site's
      open MCPs are kept in its open index too (`MishkaAutomation.Resources.Changes.HubOpenIndex`),
      so the door reads none of them.

  How it sends its tools to an agent is `list_mode`: `:auto` (the default: 50 tools or fewer are
  listed at once, `:full`, unless the list is over the site's budget,
  `MishkaAutomation.Hub.Protocol.Full.budget/1`; more are found, `:search`), `:search` (always
  found by search) or `:full` (always the full list, whatever the budget).

  ## Who may do what

  A holder of the hub's manage area (`…:automation:hub:manage`) makes, edits, pauses, resumes and
  removes the MCPs of their own site; a master those of any site (`:master_add` names the site;
  the other actions take the record's site as the tenant). Anyone with the hub area reads them.
  `:live` is the catalogue's read, run by the system.

  `:remove` deletes an MCP softly (`AshArchival`: its `archived_at` is set and every read but the
  archived ones leaves it out, so the catalogue drops it and its address answers `404`) and, in
  the same action, revokes every live key and sign-in of its address with the reason
  (`MishkaAutomation.Resources.Changes.HubMcpRemove`); the call log keeps its name
  (`MishkaAutomation.HubCall`'s `group` is a string). A deleted MCP holds no address: a new one may
  take its key. `:archived` and `:master_archived` list the archived ones; `:restore` brings one
  back paused (its revoked keys stay revoked, so new keys are made for it, and an admin looks it
  over before agents reach it again: ADR 0022), and `:permanent_destroy` (a site's, for the hub's
  manage area on its own site) or `:master_permanent_destroy` (a master's, any site) deletes an
  archived one permanently, its list of people with it.

  ## Live

  Every change is announced on `automation:hub_mcps:<site_id>:created` (`…:updated`,
  `…:destroyed`), and without the site for a master on All sites (`MishkaAutomation.Topics.hub_mcps/1`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshArchival.Resource, GuardedStruct.AshResource],
    # The MCP hub pages' reads of the MCPs (#188).
    fragments: [
      MishkaAutomation.Resources.Fragments.HubMcpAdmin,
      MishkaAutomation.Resources.Fragments.SiteFilter
    ]

  alias MishkaAutomation.Resources.Changes.{
    HubMcpOpened,
    HubMcpRemove,
    HubMcpTrust,
    HubOpenIndex,
    StillAsOpened
  }

  alias MishkaAutomation.Resources.Validations.{HubMcpKey, HubMcpOpen, HubMcpTools, HubOnSite}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @manage ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
  @area [
          "admin:dashboard:automation:hub",
          "admin:api:automation:hub",
          "admin:dashboard:automation:hub:keys",
          "admin:api:automation:hub:keys"
        ] ++ @manage
  @accesses [:staff, :people, :everyone, :open]
  @fields [
    :name,
    :summary,
    :tools,
    :apps,
    :tool_groups,
    :servers,
    :excludes,
    :master_tools,
    :reads_only,
    :access,
    :calls_a_minute,
    :calls_a_minute_each,
    :list_mode
  ]
  @list_modes [:auto, :search, :full]
  @why_doc "Why it may be called with no sign-in: needed when it becomes open to anyone, kept on the activity log."
  @people_doc "On \"Only the people I list\": the people put on its list as it is made; none leaves it to masters until people are added."
  @longest_name 80
  @key_shape ~r/^[a-z][a-z0-9_]*(-[a-z0-9_]+)*$/
  @most_tools 200
  @listed_at_once 50

  postgres do
    table "mishka_automation_hub_mcps"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :made_by, on_delete: :nilify
    end

    custom_indexes do
      index [:made_by_id], where: "made_by_id IS NOT NULL", all_tenants?: true
    end

    identity_wheres_to_sql unique_key: "archived_at IS NULL"
  end

  archive do
    exclude_read_actions([:archived, :master_archived, :master_get_archived])
    exclude_destroy_actions([:permanent_destroy, :master_permanent_destroy])
  end

  guardedstruct do
    auto_wire true

    field :name, :string, derives: "sanitize(trim, squish) validate(string, not_empty)"

    field :summary, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=300])"
  end

  actions do
    defaults [:read]

    read :live do
      description "The catalogue's read (`MishkaAutomation.Hooks.HubMadeGroups`): the site's MCPs that are not paused, by the system."
      filter expr(is_nil(paused_at))
    end

    create :add do
      description "Makes an MCP on the person's own site."
      accept [:key | @fields]
      validate {TenantContext, require_master: false}
      validate HubOnSite
      validate HubMcpKey
      validate HubMcpTools
      validate HubMcpOpen
      change relate_actor(:made_by, allow_nil?: true)
      argument :people, {:array, :uuid}, default: [], description: @people_doc
      argument :why, :string, constraints: [max_length: 200], description: @why_doc
      change HubMcpOpened

      change manage_relationship(:people, :people,
               type: :create,
               value_is_key: :user_id,
               on_no_match: {:create, :add}
             )
    end

    create :master_add do
      description "Makes an MCP on the site `site_id`: a master."
      accept [:site_id, :key | @fields]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate HubOnSite
      validate HubMcpKey
      validate HubMcpTools
      validate HubMcpOpen
      change relate_actor(:made_by, allow_nil?: true)
      argument :people, {:array, :uuid}, default: [], description: @people_doc
      argument :why, :string, constraints: [max_length: 200], description: @why_doc
      change HubMcpOpened

      change manage_relationship(:people, :people,
               type: :create,
               value_is_key: :user_id,
               on_no_match: {:create, :add}
             )
    end

    update :edit do
      description "Changes an MCP's name, tools, read only and who may use it; never its address."
      require_atomic? false
      accept @fields
      argument :why, :string, constraints: [max_length: 200], description: @why_doc
      validate {TenantContext, require_master: false}
      validate HubMcpTools
      validate HubMcpOpen
      change HubMcpOpened
      change {StillAsOpened, fields: @fields}
      change HubMcpTrust
    end

    update :master_edit do
      description "A master's Edit of an MCP of any site: its name, tools, read only and who may use it; never its address."
      require_atomic? false
      accept @fields
      argument :why, :string, constraints: [max_length: 200], description: @why_doc
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate HubMcpTools
      validate HubMcpOpen
      change HubMcpOpened
      change {StillAsOpened, fields: @fields}
      change HubMcpTrust
    end

    update :pause do
      description "Pauses an MCP: its address answers 404 and its keys wait."
      accept []
      validate {TenantContext, require_master: false}
      validate attribute_equals(:paused_at, nil), message: "This MCP is already paused."
      change set_attribute(:paused_at, &DateTime.utc_now/0)
    end

    update :resume do
      description "Turns a paused MCP on again: its keys work again."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate attribute_does_not_equal(:paused_at, nil), message: "This MCP is not paused."
      change set_attribute(:paused_at, nil)
    end

    destroy :remove do
      description "Deletes an MCP, with a reason: it is archived (its address answers 404), and every live key and sign-in of its address is revoked with it."
      require_atomic? false
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 200]
      validate {TenantContext, require_master: false}
      change filter(expr(is_nil(archived_at)))
      change HubMcpRemove
    end

    read :archived do
      description "One site's archived MCPs, the last archived first, a page at a time."
      filter expr(not is_nil(archived_at))
      prepare build(sort: [archived_at: :desc, id: :asc], load: [:numbers, :listed])
      validate {TenantContext, require_master: false}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_archived do
      description "Every site's archived MCPs: a master on All sites."
      multitenancy :bypass
      filter expr(not is_nil(archived_at))
      prepare build(sort: [archived_at: :desc, id: :asc], load: [:numbers])
      validate {TenantContext, require_master: true}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_get_archived do
      description "One archived MCP of any site."
      get? true
      multitenancy :bypass
      filter expr(not is_nil(archived_at))
      validate {TenantContext, require_master: true}
    end

    update :restore do
      description "Brings an archived MCP back, paused: its address answers again once it is resumed; the keys revoked with it stay revoked."
      accept []
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate present(:archived_at), message: "This MCP is not archived."
      change filter(expr(not is_nil(archived_at)))
      change set_attribute(:archived_at, nil)
      change set_attribute(:paused_at, &DateTime.utc_now/0)
      atomic_upgrade_with :archived
    end

    destroy :permanent_destroy do
      description "Deletes an archived MCP of the actor's site permanently, its list of people with it."
      require_atomic? false
      validate {TenantContext, require_master: false}

      validate present(:archived_at),
        message: "Archive it first; only an archived MCP is deleted permanently."
    end

    destroy :master_permanent_destroy do
      description "Deletes an archived MCP of any site permanently, its list of people with it: a master."
      multitenancy :bypass
      require_atomic? false
      validate {TenantContext, require_master: true}

      validate present(:archived_at),
        message: "Archive it first; only an archived MCP is deleted permanently."
    end
  end

  policies do
    policy action(:live) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @area}
    end

    policy action([
             :add,
             :master_add,
             :edit,
             :master_edit,
             :pause,
             :resume,
             :remove,
             :restore,
             :permanent_destroy
           ]) do
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action(:master_permanent_destroy) do
      authorize_if actor_attribute_equals(:site_id, nil)
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:hub_mcps"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
  end

  changes do
    change HubOpenIndex, on: [:create, :update, :destroy]
  end

  validations do
    validate string_length(:name, max: @longest_name),
      message: "A name is 80 letters at most."

    validate match(:key, @key_shape),
      on: [:create],
      message:
        "Small letters, digits, _ and -, starting with a letter, as in shop-orders; no - at the end or two together."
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
      constraints min_length: 1, max_length: 40
      description "Its address, `/mcp/<key>`, its keys' group and its OAuth scope; never changed."
    end

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints min_length: 1
      description "What people and agents read, #{@longest_name} letters at most."
    end

    attribute :summary, :string do
      public? true
      constraints max_length: 300
      description "What it is for."
    end

    attribute :tools, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The names of its hand-picked tools, up to #{@most_tools}."
    end

    attribute :apps, {:array, :atom} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 50
      description "Whole extensions it holds: every tool of each, now and later (ADR 0035)."
    end

    attribute :tool_groups, {:array, :string} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 50

      description "Whole tool groups it holds: every tool that carries one of these tags, now and later."
    end

    attribute :servers, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 50

      description "Whole outside servers of its site it holds, by id: every tool each lists, now and later."
    end

    attribute :excludes, {:array, :string} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 200
      description "Tool names or patterns (`runtime:*`) it never holds, whatever brings them in."
    end

    attribute :master_tools, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether its extensions and groups bring in a master's tools too; only a master sets it."
    end

    attribute :reads_only, :boolean do
      allow_nil? false
      public? true
      default true
      description "Offers only the tools that read, whatever its keys may do."
    end

    attribute :access, :atom do
      allow_nil? false
      public? true
      default :staff
      constraints one_of: @accesses

      description "Who may use it: `staff`, `people` (its list), `everyone` of the site, or `open`: anyone, with no sign-in (#188 stage 7)."
    end

    attribute :calls_a_minute, :integer do
      public? true
      constraints min: 1, max: 12_000

      description "An open MCP's calls a minute of every address together; empty: #{120}. Never past the master's ceiling (`MishkaAutomation.Hub.OpenLimits`)."
    end

    attribute :calls_a_minute_each, :integer do
      public? true
      constraints min: 1, max: 1200

      description "An open MCP's calls a minute of one address; empty: #{20}. Never past the master's ceiling (`MishkaAutomation.Hub.OpenLimits`)."
    end

    attribute :list_mode, :atom do
      allow_nil? false
      public? true
      default :auto
      constraints one_of: @list_modes

      description "How its tools are sent to an agent: `auto` (by their count and the site's budget), `search` (always found by search) or `full` (always the full list)."
    end

    attribute :paused_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :made_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    has_many :people, MishkaAutomation.HubMcpPerson do
      destination_attribute :mcp_id
      public? true
      description "The people on its list, for an MCP of `access: :people`."
    end
  end

  identities do
    identity :unique_key, [:key] do
      where expr(is_nil(archived_at))
      message "This site already has an MCP at this address."
      description "One MCP of a key on a site."
    end
  end

  @doc "Who may use an MCP: `staff`, `people`, `everyone` or `open` (anyone, no sign-in)."
  @spec accesses() :: [atom()]
  def accesses, do: @accesses

  @doc """
  The shape of an MCP's key, as of a key's name: small letters, digits, `_` and `-`, starting with
  a letter, with no `-` at the end or two together (`shop-orders`, `shop_orders`). It stays one
  word everywhere the key goes: the address `/mcp/<key>`, the OAuth scope `mcp:<key>`, and the
  names agents keep it under (`mishka-<site>-<key>`, `MishkaAutomation.Hub.Connect.client_name/2`).
  """
  @spec key_shape() :: Regex.t()
  def key_shape, do: @key_shape

  @doc "How an MCP may send its tools: `auto`, `search` or `full` (see the moduledoc)."
  @spec list_modes() :: [atom()]
  def list_modes, do: @list_modes

  @doc "The most tools an MCP holds."
  @spec most_tools() :: pos_integer()
  def most_tools, do: @most_tools

  @doc "The most tools an MCP lists to an agent at once; past it the agent finds them."
  @spec listed_at_once() :: pos_integer()
  def listed_at_once, do: @listed_at_once

  @doc "Whether `mcp` holds whole sections (`apps`, `tool_groups` or `servers`), not only picked tools."
  @spec sections?(t() | map()) :: boolean()
  def sections?(%{apps: [_ | _]}), do: true
  def sections?(%{tool_groups: [_ | _]}), do: true
  def sections?(%{servers: [_ | _]}), do: true
  def sections?(_mcp), do: false

  @doc """
  How an MCP of `tools` lists them to an agent: every one at once (`:full`) when they are
  #{@listed_at_once} or fewer, else found through the door's search (`:search`).
  """
  @spec mode([String.t()]) :: :full | :search
  def mode(tools) when length(tools) <= @listed_at_once, do: :full
  def mode(_tools), do: :search
end
