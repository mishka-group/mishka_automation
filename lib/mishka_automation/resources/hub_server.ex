# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubServer do
  @moduledoc """
  One outside server behind the MCP hub (#183, page #66): an MCP server on the internet whose
  tools join the hub of one site, each named `outside:<prefix>:<tool>`, found and called through
  the hub's door (`MishkaAutomation.Hub.Call`) like the CMS's own tools, by agents and by a
  workflow's tool step alike. The work is `MishkaAutomation.Hub.Servers`; this row keeps what a
  site said and what the hub last saw.

    * `kind`: the kind of server, a plugin on `"hub:server_kinds"` (`MishkaAutomation.Hub.ServerKind`,
      `mcp` is Automation's own); `url` its address, https only, and never inside the network
      unless the developer option allows the host (`MishkaAutomation.Hub.Servers.address_problem/1`).
    * `auth`: how the hub signs in there, a sign-in of the same event
      (`MishkaAutomation.Hub.ServerAuth`): `none`, `key` (one shared key, sealed in `sealed_key`
      with the core's `MishkaCmsCore.Settings.seal/2`, sent in `key_header`) or `oauth` (each
      person signs in once, `MishkaAutomation.HubSignIn`; a person without a sign-in sees none of
      its tools).
    * `prefix`, `group` and `first_rule`: the tools' names, their tool group, and what a tool may
      do until the site sets its policy in the Library: `by_risk` (a tool a person confirmed as
      only reading runs alone, the rest ask first, ADR 0046), `ask` (everything asks first) or
      `off` (everything is Never).
    * The limits: `calls_a_minute` per caller, `give_up_after` seconds, `stop_after` failures in a
      row before the circuit breaker opens, `try_again_after` seconds before it is tried again,
      `shorten_after` tokens of an answer a model gets.
    * `health`: `reading` (its tools are being read), `healthy`, `slow`, `unreachable` (the
      breaker is open: calls answer at once that it is off, until `try_again_after` has passed
      since `checked_at`; the minute's job asks it again at `retry_at`) or `paused`; `failures` in
      a row, `checked_at`, `last_ms`, `last_error` (a sentence, never a body).
    * `checks`: its last health checks, newest first, at most `kept_checks/0`, each
      `%{"at", "outcome", "ms", "error"}` (`outcome` is `answered`, `slow` or `missed`; `error` the
      failure's sentence), written by every read and check of
      `MishkaAutomation.Resources.Changes.HubServerHealth` (never by a call), shaped by this
      resource's `guardedstruct`. One server's Overview lists them, with no read of its own.
    * `tools`: the tool definitions as the server listed them when they were last read
      (`:refresh`), at most 200, each `%{"name", "description", "inputSchema", "annotations"}`.
    * A server of the kind `openapi` (`MishkaAutomation.Hub.Servers.OpenApi`) has more: `spec`, the
      address of its OpenAPI description; `spec_facts`, what the last read found in it; `offered`,
      a line for each operation it lists, which no read loads unless it asks; and `picked`, the
      names of those that are tools, nil while nobody picked.

  ## Who may do what

  A holder of the hub's manage area (`…:automation:hub:manage`) adds, edits, pauses, removes and
  checks the servers of their site; a master those of any site (`:master_add` names it). Anyone
  with the hub area reads them and calls their tools (`:call_tool`, as themselves, on their own
  site). `:refresh` and `:check` are also the jobs' (the `:read_tools` and `:check` triggers);
  `:take_check` is the door's before a call of a server that is off, and `:note_failure`,
  `:note_refused` and `:note_answer` after a call, all run by the system.

  A removed server (`:remove`, with a reason) keeps its row for its calls, loses its key and its
  sign-ins, and offers no tool.

  ## Live

  Every change is announced on `automation:hub_servers:<site_id>:created` (`…:updated`), and
  without the site for a master on All sites
  (`MishkaAutomation.Resources.Fragments.HubServerAdmin`), with the sealed fields taken out.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban, GuardedStruct.AshResource],
    # The MCP hub page's server form and table, and the reads One server opens one with (#66).
    fragments: [
      MishkaAutomation.Resources.Fragments.HubServerAdmin,
      MishkaAutomation.Resources.Fragments.SiteFilter
    ]

  alias MishkaAutomation.Hub.Servers.OpenApi.Description

  alias MishkaAutomation.Resources.Changes.{
    HubServerAddress,
    HubServerHealth,
    HubServerKey,
    HubServerPick,
    HubServerRemove,
    ServerToolsChanged,
    StillAsOpened,
    ToolsRunAlone
  }

  alias MishkaAutomation.Resources.Validations.{HubGroup, HubServerSetup}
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
  @system [
    :live,
    :engine_read,
    :take_check,
    :note_failure,
    :note_refused,
    :note_answer,
    :put_client
  ]
  @healths [:reading, :healthy, :slow, :unreachable, :paused]
  @setup [:name, :kind, :url, :spec, :auth, :key_header, :prefix, :group, :first_rule]
  @limits [:calls_a_minute, :give_up_after, :stop_after, :try_again_after, :shorten_after]
  @kept_checks 5
  @check_minutes 1

  postgres do
    table "mishka_automation_hub_servers"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    identity_wheres_to_sql unique_prefix: "removed_at IS NULL", unique_name: "removed_at IS NULL"

    references do
      reference :site, on_delete: :delete
      reference :added_by, on_delete: :nilify
      reference :key_changed_by, on_delete: :nilify
    end

    custom_indexes do
      index [:added_by_id], where: "added_by_id IS NOT NULL", all_tenants?: true
      index [:key_changed_by_id], where: "key_changed_by_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :check do
        action :check
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                is_nil(removed_at) and health != :paused and
                  (is_nil(retry_at) or retry_at <= now())
              )

        queue(:automation)
        scheduler_cron("*/#{@check_minutes} * * * *")
        lock_for_update?(false)
        max_attempts(1)

        worker_opts(
          unique: [
            period: 55,
            states: [:available, :scheduled, :executing],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.HubServer.Workers.Check)
        scheduler_module_name(MishkaAutomation.HubServer.Schedulers.Check)
      end

      trigger :read_tools do
        action :refresh
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(is_nil(removed_at) and health == :reading)
        queue(:automation)
        scheduler_cron(false)
        lock_for_update?(false)
        max_attempts(1)
        worker_module_name(MishkaAutomation.HubServer.Workers.ReadTools)
        scheduler_module_name(MishkaAutomation.HubServer.Schedulers.ReadTools)
      end
    end
  end

  # The shapes of the row's lists and maps; `HubServerHealth` builds them through
  # `__guarded_change__/1`.
  guardedstruct do
    sub_field :checks, list(struct()), structs: true do
      field :at, String.t(), enforce: true, derives: "validate(datetime)"

      field :outcome, String.t(),
        enforce: true,
        derives: "validate(enum=String[answered::slow::missed])"

      field :ms, integer(), derives: "validate(optional=[integer])"
      field :error, String.t(), derives: "validate(optional=[string, max_len=300])"
    end

    sub_field :spec_facts, struct() do
      field :setup, String.t(), enforce: true, derives: "validate(string, max_len=64)"
      field :hash, String.t(), enforce: true, derives: "validate(string, max_len=64)"
      field :etag, String.t(), derives: "validate(optional=[string, max_len=200])"
      field :title, String.t(), derives: "validate(optional=[string, max_len=200])"
      field :version, String.t(), derives: "validate(optional=[string, max_len=60])"
      field :openapi, String.t(), enforce: true, derives: "validate(string, max_len=20)"
      field :listed, integer(), enforce: true, derives: "validate(integer)"
      field :left, integer(), enforce: true, derives: "validate(integer)"
      field :names, list(String.t()), derives: "validate(list, max_len=5)"
      field :asks, String.t(), derives: "validate(optional=[string, max_len=80])"
      field :typed, list(String.t()), derives: "validate(list, max_len=20)"

      sub_field :reasons, list(struct()), structs: true do
        field :name, String.t(), enforce: true, derives: "validate(string, max_len=128)"
        field :why, String.t(), enforce: true, derives: "validate(string, max_len=20)"
      end
    end

    field :offered, list(struct()), structs: Description
  end

  actions do
    defaults [:read]

    read :live do
      description "The catalogue's read (`MishkaAutomation.Hub.Servers.tools/1`): the site's servers that are not removed, by the system."
      filter expr(is_nil(removed_at))
    end

    read :engine_read do
      description "The triggers' read: every site's servers when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :add do
      description "Adds an outside server to the person's own site; the hub reads its tools after the save."
      accept @setup ++ @limits

      argument :key, :string,
        sensitive?: true,
        constraints: [max_length: 4000],
        description: "The shared key, for a server that signs in with one; sealed when saved."

      validate {TenantContext, require_master: false}
      change HubServerAddress
      validate HubServerSetup
      validate HubGroup
      change relate_actor(:added_by, allow_nil?: true)
      change HubServerKey
      change HubServerHealth
    end

    create :master_add do
      description "Adds an outside server to the site `site_id`: a master."
      accept [:site_id | @setup ++ @limits]

      argument :key, :string,
        sensitive?: true,
        constraints: [max_length: 4000],
        description: "The shared key, for a server that signs in with one; sealed when saved."

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change HubServerAddress
      validate HubServerSetup
      validate HubGroup
      change relate_actor(:added_by, allow_nil?: true)
      change HubServerKey
      change HubServerHealth
    end

    update :edit do
      description "Changes a server's address, sign-in, tools and limits; an empty key keeps the sealed one. The hub reads its tools again."
      require_atomic? false
      accept @setup ++ @limits

      argument :key, :string,
        sensitive?: true,
        constraints: [max_length: 4000],
        description: "A new shared key, or nothing to keep the sealed one."

      validate {TenantContext, require_master: false}
      validate attribute_equals(:removed_at, nil), message: "A removed server cannot be changed."
      change HubServerAddress
      validate HubServerSetup
      validate HubGroup
      change HubServerKey
      change HubServerHealth
      change {StillAsOpened, fields: @setup ++ @limits}
    end

    update :master_edit do
      description "A master's Edit of a server of any site. Changes a server's address, sign-in, tools and limits; an empty key keeps the sealed one. The hub reads its tools again."
      require_atomic? false
      accept @setup ++ @limits

      argument :key, :string,
        sensitive?: true,
        constraints: [max_length: 4000],
        description: "A new shared key, or nothing to keep the sealed one."

      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate attribute_equals(:removed_at, nil), message: "A removed server cannot be changed."
      change HubServerAddress
      validate HubServerSetup
      validate HubGroup
      change HubServerKey
      change HubServerHealth
      change {StillAsOpened, fields: @setup ++ @limits}
    end

    update :limits do
      description "Changes what the hub does before and around every call to the server."
      accept @limits
      validate {TenantContext, require_master: false}
      validate attribute_equals(:removed_at, nil), message: "A removed server cannot be changed."
    end

    update :pick do
      description "Picks which operations of an API's description are tools, at most 200: `add` and `drop` by name. The hub reads its tools again."
      require_atomic? false
      accept []

      argument :add, {:array, :string},
        default: [],
        constraints: [max_length: 2000, items: [max_length: 128]],
        description: "The names that become tools, from the operations its description lists."

      argument :drop, {:array, :string},
        default: [],
        constraints: [max_length: 2000, items: [max_length: 128]],
        description: "The names that are no tool any more."

      validate {TenantContext, require_master: false}

      validate attribute_equals(:kind, "openapi"),
        message: "Only the operations of an API are picked."

      validate attribute_equals(:removed_at, nil), message: "A removed server cannot be changed."

      validate attribute_does_not_equal(:health, :paused),
        message: "It is paused. Turn it on first."

      change HubServerPick
      change HubServerHealth
    end

    update :rotate_key do
      description "Gives the server a new shared key; the old one stops when this is saved."
      require_atomic? false
      accept []

      argument :key, :string,
        allow_nil?: false,
        sensitive?: true,
        constraints: [min_length: 1, max_length: 4000]

      validate {TenantContext, require_master: false}
      validate attribute_equals(:auth, "key"), message: "This server does not sign in with a key."
      validate attribute_equals(:removed_at, nil), message: "A removed server cannot be changed."
      change HubServerKey
    end

    update :pause do
      description "Pauses a server: its tools leave the hub and a call to one is refused at once."
      require_atomic? false
      accept []

      argument :why, :string,
        constraints: [max_length: 300],
        description: "Why it is paused, kept with it."

      validate {TenantContext, require_master: false}
      validate attribute_equals(:removed_at, nil), message: "A removed server cannot be paused."
      change filter(expr(health != :paused and is_nil(removed_at)))
      change set_attribute(:health, :paused)
      change set_attribute(:paused_why, arg(:why))
    end

    update :resume do
      description "Turns a paused server on again: the hub reads its tools again."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate attribute_equals(:health, :paused), message: "This server is not paused."
      change filter(expr(health == :paused))
      change set_attribute(:paused_why, nil)
      change HubServerHealth
    end

    update :remove do
      description "Takes a server off the hub for good, with a reason: its tools are gone for every caller, its key and every sign-in are deleted."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 300]
      validate {TenantContext, require_master: false}
      validate attribute_equals(:removed_at, nil), message: "This server is already removed."
      change filter(expr(is_nil(removed_at)))
      change set_attribute(:removed_at, &DateTime.utc_now/0)
      change set_attribute(:removed_why, arg(:why))
      change HubServerRemove
    end

    update :refresh do
      description "Reads the server's tool list again (\"Refresh its tools\"), and the `:read_tools` job after a save."
      require_atomic? false
      transaction? false
      accept []
      validate attribute_equals(:removed_at, nil), message: "A removed server has no tools."
      change {HubServerHealth, now: true}
    end

    update :check do
      description "Asks the server whether it answers (\"Check now\", and the `:check` job every minute, less often while it stays down): closes or opens its circuit breaker."
      require_atomic? false
      transaction? false
      accept []
      validate attribute_equals(:removed_at, nil), message: "A removed server is not checked."
      change {HubServerHealth, check: true}
    end

    update :take_check do
      description "The door's: a call takes the one check of a server that is off, when the hub did not ask it for `try_again_after` seconds. Another call finds it taken."
      accept []

      change filter(
               expr(
                 health == :unreachable and
                   (is_nil(checked_at) or
                      datetime_add(checked_at, try_again_after, :second) <= now())
               )
             )

      change atomic_update(:checked_at, expr(now()))
    end

    update :note_failure do
      description "The door's: one more call failed in a row; at `stop_after` the breaker opens until `try_again_after` has passed."
      require_atomic? false
      accept []
      argument :error, :string, constraints: [max_length: 300]
      change {HubServerHealth, failed: true}
    end

    update :note_answer do
      description "The door's: a call was answered after failures, so the breaker closes."
      require_atomic? false
      accept []
      argument :ms, :integer, constraints: [min: 0]
      change set_attribute(:refused_at, nil)
      change {HubServerHealth, answered: true}
    end

    update :note_refused do
      description "The door's: the server refused the hub's shared key. The server answers, so its health stays."
      accept []
      validate attribute_equals(:auth, "key"), message: "This server does not sign in with a key."
      change filter(expr(is_nil(refused_at)))
      change set_attribute(:refused_at, &DateTime.utc_now/0)
    end

    update :put_client do
      description "The OAuth sign-in's: keeps the client the authorization server registered for this server, sealed."
      accept []
      argument :sealed, :string, sensitive?: true
      change set_attribute(:oauth_client, arg(:sealed))
    end

    action :call_tool, :map do
      description "Calls one of the server's tools as the actor, on the actor's site: what the hub's door runs (`MishkaAutomation.Hub.Call`)."
      argument :server_id, :uuid, allow_nil?: false
      argument :tool, :string, allow_nil?: false, constraints: [max_length: 200]
      argument :arguments, :map, default: %{}
      run MishkaAutomation.Resources.Actions.HubServerCall
    end
  end

  policies do
    bypass [action([:check, :refresh, :engine_read]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@system) do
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
             :limits,
             :pick,
             :rotate_key,
             :pause,
             :resume,
             :remove
           ]) do
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action([:refresh, :check]) do
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action(:call_tool) do
      authorize_if {AccessPermissions, permissions: @area}
    end

    policy action_type([:read, :update]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:hub_servers"
    transform &MishkaAutomation.HubServer.message/1
  end

  changes do
    change ServerToolsChanged, on: [:create, :update]
    change ToolsRunAlone, on: [:update]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 40
      description "Shown on the hub and in the call log."
    end

    attribute :kind, :string do
      allow_nil? false
      public? true
      default "mcp"
      constraints max_length: 40
      description "The kind of server: a key of `\"hub:server_kinds\"`."
    end

    attribute :url, :string do
      allow_nil? false
      public? true
      constraints max_length: 2000
      description "Its address: https, a host, no sign-in or fragment in it."
    end

    attribute :auth, :string do
      allow_nil? false
      public? true
      default "oauth"
      constraints max_length: 40

      description "How the hub signs in there: `none`, `key`, `oauth`, or a sign-in a plugin adds."
    end

    attribute :key_header, :string do
      allow_nil? false
      public? true
      default "Authorization"
      constraints max_length: 80, match: ~r/^[A-Za-z0-9-]+$/
      description "The header the shared key is sent in."
    end

    attribute :sealed_key, :string do
      sensitive? true
      description "The shared key, sealed (`MishkaCmsCore.Settings.seal/2`); never public."
    end

    attribute :key_hint, :string do
      public? true
      sensitive? true
      constraints max_length: 16

      description "The key's first letters, to tell keys apart on a page; a part of the key, so never in an agent's answer."
    end

    attribute :key_changed_at, :utc_datetime_usec, public?: true

    attribute :oauth_client, :string do
      sensitive? true
      description "The OAuth client registered for this server, sealed."
    end

    attribute :prefix, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 30, match: ~r/^[a-z][a-z0-9_]*$/
      description "Its tools are named `outside:<prefix>:<tool>`."
    end

    attribute :group, :string do
      allow_nil? false
      public? true
      default "dev"
      constraints max_length: 40
      description "The tool group its tools belong to."
    end

    attribute :first_rule, :atom do
      allow_nil? false
      public? true
      default :by_risk
      constraints one_of: [:by_risk, :ask, :off]
      description "What its tools may do until the site sets their policy."
    end

    attribute :calls_a_minute, :integer do
      allow_nil? false
      public? true
      default 120
      constraints min: 1, max: 6000
    end

    attribute :give_up_after, :integer do
      allow_nil? false
      public? true
      default 20
      constraints min: 1, max: 300
      description "Seconds a call may take."
    end

    attribute :stop_after, :integer do
      allow_nil? false
      public? true
      default 5
      constraints min: 1, max: 50
      description "Failures in a row before the circuit breaker opens."
    end

    attribute :try_again_after, :integer do
      allow_nil? false
      public? true
      default 60
      constraints min: 5, max: 3600
      description "Seconds before an open breaker lets the server be tried again."
    end

    attribute :shorten_after, :integer do
      allow_nil? false
      public? true
      default 8000
      constraints min: 500, max: 50_000
      description "Tokens of an answer a model gets; the rest is cut with a note."
    end

    attribute :health, :atom do
      allow_nil? false
      public? true
      default :reading
      constraints one_of: @healths
    end

    attribute :failures, :integer, allow_nil?: false, public?: true, default: 0
    attribute :retry_at, :utc_datetime_usec, public?: true
    attribute :down_since, :utc_datetime_usec, public?: true
    attribute :checked_at, :utc_datetime_usec, public?: true
    attribute :last_ms, :integer, public?: true
    attribute :last_error, :string, public?: true, constraints: [max_length: 300]

    attribute :refused_at, :utc_datetime_usec do
      public? true

      description "When a call was first refused with the shared key (401 or 403); nil once a call works, or with a new key."
    end

    attribute :checks, {:array, :map} do
      allow_nil? false
      public? true
      default []
      description "Its last health checks, newest first; see the moduledoc."
    end

    attribute :tools, {:array, :map}, allow_nil?: false, public?: true, default: []
    attribute :tools_read_at, :utc_datetime_usec, public?: true
    attribute :protocol_version, :string, public?: true, constraints: [max_length: 20]

    attribute :spec, :string do
      public? true
      constraints max_length: 2000

      description "The address of the service's OpenAPI description, for a server of the kind `openapi`."
    end

    attribute :spec_facts, :map do
      public? true
      description "What the last read found in the description; see the moduledoc."
    end

    attribute :picked, {:array, :string} do
      public? true
      constraints max_length: 200, items: [max_length: 128]
      description "The operations that are tools, by name; none said, all of a short description."
    end

    attribute :offered, {:array, :map} do
      allow_nil? false
      public? true
      default []
      select_by_default? false

      description "A line for each operation the description lists: its name, title, method, path, tag and why it is no tool."
    end

    attribute :paused_why, :string, public?: true, constraints: [max_length: 300]
    attribute :removed_at, :utc_datetime_usec, public?: true
    attribute :removed_why, :string, public?: true, constraints: [max_length: 300]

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

    belongs_to :added_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :key_changed_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    has_many :sign_ins, MishkaAutomation.HubSignIn do
      destination_attribute :server_id
      public? true
    end
  end

  identities do
    identity :unique_prefix, [:prefix], where: expr(is_nil(removed_at))
    identity :unique_name, [:name], where: expr(is_nil(removed_at))
  end

  @doc """
  The PubSub message of a server: its notification with the sealed fields taken out, and with no
  `offered`, which may be 2,000 lines nobody who follows the servers draws.
  """
  @spec message(Ash.Notifier.Notification.t()) :: Ash.Notifier.Notification.t()
  def message(%{data: %__MODULE__{} = server} = notification),
    do: %{notification | data: %{sealed_out(server) | offered: nil}, changeset: nil}

  @doc "`server` with its sealed key and OAuth client taken out."
  @spec sealed_out(t) :: t when t: struct()
  def sealed_out(%__MODULE__{} = server), do: %{server | sealed_key: nil, oauth_client: nil}

  @doc "Who reads a server also reads its operations (`MishkaAutomation.HubOperationRow`): one list for both."
  @spec readers() :: [String.t()]
  def readers, do: @area

  @doc "How many health checks a server keeps."
  @spec kept_checks() :: pos_integer()
  def kept_checks, do: @kept_checks

  @doc """
  How many minutes apart the `:check` job asks every live server whether it answers: its cron is
  built from it, and a server's page says it.
  """
  @spec check_minutes() :: pos_integer()
  def check_minutes, do: @check_minutes

  @doc "What a server's health may be."
  @spec healths() :: [atom()]
  def healths, do: @healths
end
