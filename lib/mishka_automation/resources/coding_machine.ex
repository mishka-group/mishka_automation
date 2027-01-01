# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CodingMachine do
  @moduledoc """
  A machine a coding agent of a site works on (#71, ADR 0059). It is only a place to work: the
  rules stay on the site.

  Its `kind` is how work reaches it: `:mcp` (a person starts their own agent there, which pulls
  tasks through the MCP hub), `:runner` (the runner program starts the agent with nobody there) or
  `:server` (the same runner beside the CMS, one a site, which also runs the checks).

  ## Its life

  | `state` | When |
  |---|---|
  | `:waiting` | it was made, and its pairing code still works |
  | `:not_paired` | the code ended unused; one that never called is removed a day later |
  | `:connected`, `:idle` | it called within the last #{5} minutes, or not |
  | `:paused` | it takes no new task; one it holds goes on |
  | `:key_ended` | an `:mcp` machine whose key was revoked on the hub, or ended there: its agent cannot call |
  | `:unpaired` | its key stopped at once; `:undo_unpair` brings it back until `closed_at`, which for the server runner is at once |

  A code works once and ends in ten minutes (`MishkaAutomation.Coding.Machines.Code`). What it is
  traded for depends on the kind: an `:mcp` machine is tied to the hub client that sent the code
  (`hub_client`, the person's own sign-in, no new key), a runner gets a key of its own, good only
  at the runner's door (`MishkaAutomationWeb.Coding.RunnerController`). Only hashes are kept.

  `:unpair` ends that hub client at once and `:undo_unpair` gives it its time back; ten minutes
  later `:close` revokes it for good. `:new_key` does so at once and asks for a new pairing. An
  agent may sign in with a key that is used for more than this machine: `:unpair` with `keep_key`
  takes only the machine off, and that key goes on (`key_kept`).

  ## Who

  `automation:agents` reads the machines of a site, `automation:agents:write` makes and changes
  them, and an owner may unpair their own. A master works on any site.

  ## Real time

  Every write is announced on `MishkaAutomation.Topics.coding/1` as `"machine"`, without the code,
  the key or their hashes.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban, GuardedStruct.AshResource]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding

  alias MishkaAutomation.Coding.Machines.{
    Client,
    Fits,
    LookAgain,
    PairAgent,
    Price,
    PutCode,
    Release
  }

  alias MishkaAutomation.Resources.Calculations.PersonText
  alias MishkaAutomation.Resources.Checks.OwnRow
  alias MishkaAutomation.Resources.Validations.SitePeople
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:agents:write", "admin:api:automation:agents:write"]
  @readers ["admin:dashboard:automation:agents", "admin:api:automation:agents"] ++ @writers
  @limits [:at_once, :hours, :wait_hours, :when_off, :project_ids]
  @system [
    :bind,
    :sign_in_as,
    :restarted,
    :exchange,
    :hear,
    :burn,
    :close,
    :forget,
    :by_key,
    :engine_read
  ]
  @said [:version, :agents, :boxes, :programs, :reach, :pushes]
  @undo_minutes 10
  @connected_minutes 5

  postgres do
    table "mishka_automation_coding_machines"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    identity_wheres_to_sql name_in_site: "unpaired_at IS NULL",
                           one_machine: "unpaired_at IS NULL",
                           one_server: "kind = 'server' AND unpaired_at IS NULL"

    references do
      reference :site, on_delete: :delete
      reference :owner, on_delete: :nilify
      reference :made_by, on_delete: :nilify
      reference :priced_by, on_delete: :nilify
      reference :hub_client, on_delete: :nilify
    end

    custom_indexes do
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true
      index [:made_by_id], where: "made_by_id IS NOT NULL", all_tenants?: true
      index [:hub_client_id], where: "hub_client_id IS NOT NULL", all_tenants?: true
      index [:priced_by_id], where: "priced_by_id IS NOT NULL", all_tenants?: true
      index [:code_hash], where: "code_hash IS NOT NULL", unique: true
      index [:key_hash], where: "key_hash IS NOT NULL", unique: true
    end
  end

  oban do
    triggers do
      trigger :close do
        action :close
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(is_nil(closed_at) and unpaired_at < ago(^@undo_minutes, :minute))
        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.CodingMachine.Workers.Close)
        scheduler_module_name(MishkaAutomation.CodingMachine.Schedulers.Close)
      end

      trigger :forget do
        action :forget
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(is_nil(paired_at) and is_nil(last_seen_at) and code_ends_at < ago(1, :day))
        queue(:automation)
        scheduler_cron("29 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.CodingMachine.Workers.Forget)
        scheduler_module_name(MishkaAutomation.CodingMachine.Schedulers.Forget)
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :unpaired_why, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=300])"
  end

  actions do
    read :read do
      description "The machines of one site, by name."
      primary? true
      pagination offset?: true, keyset?: true, required?: false, countable: true
    end

    read :list do
      description "The machines of one site that were not unpaired: the server runner first, then by name."
      pagination offset?: true, required?: false, countable: true
      argument :q, :string, constraints: [max_length: 40]
      prepare {MishkaAutomation.Coding.Machines.List, []}
    end

    read :master_list do
      description "The machines of every site that were not unpaired: a master on All sites."
      multitenancy :bypass_all
      pagination offset?: true, required?: false, countable: true
      argument :q, :string, constraints: [max_length: 40]
      validate {TenantContext, require_master: true}
      prepare {MishkaAutomation.Coding.Machines.List, []}
    end

    read :pick do
      description "The paired machines a task may be made for, a page at a time (`MishkaAutomationWeb.Coding.TaskChoices.machines/2` scopes it to one site)."
      multitenancy :bypass
      pagination offset?: true, required?: false
      filter expr(is_nil(unpaired_at) and not is_nil(paired_at))
    end

    read :master_get do
      description "One machine of any site by id: a master's page."
      get? true
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
    end

    read :by_key do
      description "The machine a runner's key belongs to, by the key's hash: the runner's door."
      get? true
      argument :key_hash, :string, allow_nil?: false, sensitive?: true
      filter expr(key_hash == ^arg(:key_hash) and is_nil(unpaired_at))
    end

    read :engine_read do
      description "The triggers' read: every site's machines when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :pair do
      description "Makes a machine of the person's own site and its pairing code, which comes back once."
      primary? true
      accept [:name, :kind, :owner_id, :agent | @limits]
      validate {TenantContext, require_master: false}
      validate {SitePeople, field: :owner_id, masters: :to_masters}
      validate Fits
      change relate_actor(:made_by, allow_nil?: true)
      change PutCode
    end

    create :master_pair do
      description "Makes a machine of the site a master picks and its pairing code, which comes back once."
      accept [:site_id, :name, :kind, :owner_id, :agent | @limits]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {SitePeople, field: :owner_id, masters: :to_masters}
      validate Fits
      change relate_actor(:made_by, allow_nil?: true)
      change PutCode
    end

    update :edit do
      description "Changes a machine's name, owner or limits, or what its model costs."
      primary? true
      require_atomic? false
      accept [:name, :owner_id, :price | @limits]
      validate {TenantContext, require_master: false}
      validate attribute_equals(:unpaired_at, nil), message: "This machine was unpaired."
      validate {SitePeople, field: :owner_id, masters: :to_masters}, where: changing(:owner_id)
      validate Fits
      change Price.Typed
      change LookAgain
    end

    update :new_code do
      description "A new pairing code for a machine that is not paired, or one unpaired for good; the code before it stops."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate {Fits, only: :unpaired}
      change set_attribute(:unpaired_at, nil)
      change set_attribute(:unpaired_why, nil)
      change set_attribute(:key_kept, false)
      change set_attribute(:closed_at, nil)
      change set_attribute(:paired_at, nil)
      change set_attribute(:hub_client_id, nil)
      change PutCode
    end

    update :pause do
      description "It takes no new task; one it holds goes on."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate attribute_equals(:unpaired_at, nil), message: "This machine was unpaired."
      change set_attribute(:paused_at, &DateTime.utc_now/0)
      change LookAgain
    end

    update :resume do
      description "It takes work again."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change set_attribute(:paused_at, nil)
      change LookAgain
    end

    update :restart do
      description "Its runner ends the program of each agent it has and goes on in the same conversation, once."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}

      validate attribute_does_not_equal(:kind, :mcp),
        message: "You start the agent of this machine yourself, so there is no runner."

      validate attribute_equals(:unpaired_at, nil), message: "This machine was unpaired."
      validate present(:key_hash), message: "This machine is not paired yet."
      change set_attribute(:restart_at, &DateTime.utc_now/0)
    end

    update :restarted do
      description "Its runner says that it started its agents again (`MishkaAutomation.Coding.Dispatch`)."
      require_atomic? false
      accept []
      change set_attribute(:restart_at, nil)
    end

    update :unpair do
      description "Its key stops at once, with a reason, unless it is kept. It can be undone for ten minutes, except for the server runner."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 300]

      argument :keep_key, :boolean,
        default: false,
        description: "Whether the key its agent signs in with goes on, for its other uses."

      validate {TenantContext, require_master: false}

      validate attribute_equals(:unpaired_at, nil), message: "This machine was unpaired already."
      change set_attribute(:unpaired_at, &DateTime.utc_now/0)
      change set_attribute(:unpaired_why, arg(:why))
      change set_attribute(:key_kept, arg(:keep_key))
      change {Client, to: :hold}, where: attribute_does_not_equal(:kind, :server)

      # A site has one server runner: its place is free at once, so there is no way back.
      change set_attribute(:closed_at, &DateTime.utc_now/0),
        where: attribute_equals(:kind, :server)

      change set_attribute(:key_hash, nil), where: attribute_equals(:kind, :server)
      change {Client, to: :revoke}, where: attribute_equals(:kind, :server)
      change Release
      change LookAgain
    end

    update :undo_unpair do
      description "Brings an unpaired machine back with the key it had, while that is not ended for good."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate {Fits, only: :undo}
      change filter(expr(is_nil(closed_at)))
      change set_attribute(:unpaired_at, nil)
      change set_attribute(:unpaired_why, nil)
      change set_attribute(:key_kept, false)
      change {Client, to: :release}
    end

    update :new_key do
      description "Ends the machine's key at once and for good, with a reason, and makes a new pairing code, which comes back once."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 300]
      validate {TenantContext, require_master: false}
      validate attribute_equals(:unpaired_at, nil), message: "This machine was unpaired."
      change Release
      change {Client, to: :revoke}
      change set_attribute(:key_hash, nil)
      change set_attribute(:hub_client_id, nil)
      change set_attribute(:paired_at, nil)
      change PutCode
    end

    update :bind do
      description "Ties a machine to the hub client that sent its code (`MishkaAutomation.Coding.Machines.pair_agent/2`)."
      accept [:hub_client_id]
      change set_attribute(:paired_at, &DateTime.utc_now/0)
      change set_attribute(:last_seen_at, &DateTime.utc_now/0)
      change set_attribute(:code_hash, nil)
      change set_attribute(:code_ends_at, nil)
    end

    update :sign_in_as do
      description "Ties a runner to the hub client the agents it starts sign in as (`MishkaAutomation.Coding.Dispatch.Ready.client/1`), and ends the one before."
      require_atomic? false
      accept [:hub_client_id]
      change {Client, to: :replace}
    end

    update :exchange do
      description "Gives a runner its key for its code (`MishkaAutomation.Coding.Machines.pair_runner/3`)."
      accept [:key_hash | @said]
      change set_attribute(:paired_at, &DateTime.utc_now/0)
      change set_attribute(:last_seen_at, &DateTime.utc_now/0)
      change set_attribute(:code_hash, nil)
      change set_attribute(:code_ends_at, nil)
    end

    update :hear do
      description "Notes that a runner called, and what its machine has now."
      accept @said
      change set_attribute(:last_seen_at, &DateTime.utc_now/0)
    end

    update :burn do
      description "Ends an open pairing code before its time, after too many wrong ones."
      accept []
      change set_attribute(:code_hash, nil)
      change set_attribute(:code_ends_at, &DateTime.utc_now/0)
    end

    update :close do
      description "Ends the key of an unpaired machine for good, once it can no longer be undone (`:close`)."
      require_atomic? false
      accept []
      change filter(expr(not is_nil(unpaired_at) and is_nil(closed_at)))
      change set_attribute(:closed_at, &DateTime.utc_now/0)
      change set_attribute(:key_hash, nil)
      change {Client, to: :revoke}
    end

    destroy :forget do
      description "Removes a machine whose code was never used, a day after it ended (`:forget`)."
      primary? true
      change filter(expr(is_nil(paired_at) and is_nil(last_seen_at)))
    end

    action :pair_agent, :map do
      description "Pairs this machine, the computer you run on, with this site: call it when a person says \"Pair this machine with the code 7K2-94Q\". The code is made on the page Coding agents. Do it once; then read the tasks."

      argument :pairing_token, :string,
        allow_nil?: false,
        constraints: [min_length: 6, max_length: 20],
        description: "The code of the page, such as 7K2-94Q."

      run PairAgent
    end
  end

  policies do
    bypass [action([:close, :forget, :engine_read]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@system) do
      forbid_if always()
    end

    policy action_type([:read, :action]) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action([:unpair, :undo_unpair]) do
      authorize_if {OwnRow, by: [:owner_id]}
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action([:pair, :master_pair, :edit, :pause, :resume, :restart, :new_code, :new_key]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action_type([:read, :create, :update]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    transform &MishkaAutomation.CodingMachine.message/1

    publish_all :create, [[nil, :site_id], "agents"], event: "machine"
    publish_all :update, [[nil, :site_id], "agents"], event: "machine"
    publish_all :destroy, [[nil, :site_id], "agents"], event: "machine"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :ci_string do
      allow_nil? false
      public? true
      constraints max_length: 40, trim?: true, allow_empty?: false
      description "Its name, unique among the machines of the site that are not unpaired."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :mcp
      constraints one_of: [:mcp, :runner, :server]

      description "How work reaches it: its agent pulls (mcp), a runner takes signed tasks (runner), or the runner beside the CMS (server)."
    end

    attribute :agent, :string do
      allow_nil? false
      public? true
      default "claude_code"
      constraints max_length: 80
      description "The key of its coding agent (`MishkaAutomation.Coding.Agent`)."
    end

    attribute :at_once, :integer do
      allow_nil? false
      public? true
      default 1

      description "How many tasks it takes at once: 1 to 8, on the server runner 1 to 32 (`MishkaAutomation.Coding.Machines.Fits`)."
    end

    attribute :hours, :atom do
      allow_nil? false
      public? true
      default :any
      constraints one_of: [:any, :day, :night]
      description "When it may work: any time, 08:00 to 18:00, or 20:00 to 06:00."
    end

    attribute :wait_hours, :integer do
      allow_nil? false
      public? true
      default 2
      constraints min: 0, max: 72
      description "How many hours a step waits while it is off; 0 does not wait."
    end

    attribute :when_off, :atom do
      allow_nil? false
      public? true
      default :api
      constraints one_of: [:api, :stop]

      description "What a step does after that wait: uses the API model, or stops and tells its owner."
    end

    attribute :project_ids, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      description "The projects that may send it work."
    end

    attribute :code_hash, :string, sensitive?: true
    attribute :code_ends_at, :utc_datetime_usec, public?: true
    attribute :key_hash, :string, sensitive?: true

    attribute :client_ended_from, :utc_datetime_usec,
      description: "When its hub client would have ended, kept while it is unpaired."

    attribute :paired_at, :utc_datetime_usec, public?: true
    attribute :paused_at, :utc_datetime_usec, public?: true

    attribute :restart_at, :utc_datetime_usec,
      public?: true,
      description: "When a person asked its runner to start its agents again, until it did."

    attribute :unpaired_at, :utc_datetime_usec, public?: true
    attribute :unpaired_why, :string, public?: true, constraints: [max_length: 300]

    attribute :key_kept, :boolean,
      allow_nil?: false,
      default: false,
      public?: true,
      description: "Whether the key of its agent went on when it was unpaired."

    attribute :closed_at, :utc_datetime_usec,
      public?: true,
      description: "When its key ended for good after it was unpaired."

    attribute :version, :string,
      public?: true,
      constraints: [max_length: 40],
      description: "The version of its runner, as the runner said."

    attribute :agents, {:array, :string},
      allow_nil?: false,
      public?: true,
      default: [],
      description: "The agents its runner found on it."

    attribute :boxes, {:array, :string},
      allow_nil?: false,
      public?: true,
      default: [],
      description: "The boxes its runner can start."

    attribute :programs, {:array, :map},
      allow_nil?: false,
      default: [],
      description:
        "For each agent its `version` in the sandbox, the `model` the machine names, and whether it has that model's `key`: yes or no, never the key."

    attribute :reach, {:array, :map},
      allow_nil?: false,
      default: [],
      description: "What an agent reaches from each `box`: `nothing` or `listed`."

    attribute :pushes, {:array, :string},
      allow_nil?: false,
      default: [],
      public?: true,
      description: "The repositories its owner lets its runner push to, by address."

    attribute :price, :map,
      public?: true,
      description:
        "What a person says 1M tokens of its model cost (`MishkaAutomation.Coding.Machines.Price`); nil: the price list."

    attribute :priced_at, :utc_datetime_usec, public?: true

    attribute :last_seen_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :owner, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :made_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :priced_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :hub_client, MishkaAutomation.HubClient, public?: true
    has_many :tasks, MishkaAutomation.CodingTask, destination_attribute: :machine_id
  end

  calculations do
    calculate :seen_at,
              :utc_datetime_usec,
              expr(
                if kind == :mcp and not is_nil(hub_client.last_used_at) do
                  hub_client.last_used_at
                else
                  last_seen_at
                end
              ),
              public?: true

    calculate :state,
              :atom,
              expr(
                cond do
                  not is_nil(unpaired_at) -> :unpaired
                  is_nil(paired_at) and code_ends_at > now() -> :waiting
                  is_nil(paired_at) -> :not_paired
                  not is_nil(paused_at) -> :paused
                  kind == :mcp and not is_nil(hub_client.revoked_at) -> :key_ended
                  kind == :mcp and hub_client.ends_at <= now() -> :key_ended
                  seen_at > ago(^@connected_minutes, :minute) -> :connected
                  true -> :idle
                end
              ),
              public?: true,
              constraints: [
                one_of: [
                  :unpaired,
                  :waiting,
                  :not_paired,
                  :paused,
                  :key_ended,
                  :connected,
                  :idle
                ]
              ]

    calculate :key_name, :string, expr(hub_client.name),
      public?: true,
      description: "What the hub calls the key its agent signs in with."

    calculate :developer_id, :uuid, expr(owner_id || hub_client.user_id),
      description: "Who works there: its owner, or the person its agent signs in as."

    calculate :owner_text, :string, {PersonText, relationship: :owner}, public?: true
    calculate :priced_by_text, :string, {PersonText, relationship: :priced_by}, public?: true
  end

  aggregates do
    count :holding, :tasks do
      description "How many tasks its agent has now."
      filter expr(state not in [:ready, :done, :failed, :stopped])
      authorize? false
    end
  end

  identities do
    identity :name_in_site, [:name] do
      where expr(is_nil(unpaired_at))
      message "Another machine has this name."
    end

    identity :one_machine, [:hub_client_id] do
      where expr(is_nil(unpaired_at))
      message "This agent is a machine already."
    end

    identity :one_server, [:kind] do
      where expr(kind == :server and is_nil(unpaired_at))
      message "This site has its server runner."
    end
  end

  @doc """
  The machine `id` as `reader` may read it: any site's for a master, else one of their own site.
  `load` is loaded with it.
  """
  @spec of(String.t(), map(), list()) :: {:ok, t()} | {:error, term()}
  def of(id, reader, load \\ []), do: Coding.one(__MODULE__, id, reader, load)

  @doc "Runs the update `action` on `machine` as `actor`, on the machine's own site."
  @spec change(t(), atom(), map(), map()) :: {:ok, t()} | {:error, term()}
  defdelegate change(machine, action, params, actor), to: Coding

  @doc "The permission names that make and change machines, on both surfaces."
  @spec writers() :: [String.t()]
  def writers, do: @writers

  @doc "The permission names that read machines, on both surfaces."
  @spec readers() :: [String.t()]
  def readers, do: @readers

  @doc "What a runner says of its machine and the site keeps (`MishkaAutomation.Coding.Machines.Hello`)."
  @spec said() :: [atom()]
  def said, do: @said

  @doc "How many minutes an unpaired machine can be brought back."
  @spec undo_minutes() :: pos_integer()
  def undo_minutes, do: @undo_minutes

  @doc "How many minutes after its last call a machine still reads as connected."
  @spec connected_minutes() :: pos_integer()
  def connected_minutes, do: @connected_minutes

  @doc """
  The PubSub message of a machine: its notification without the clear code or key of the write and
  without their hashes, so no page or plugin that follows the machines ever holds one.
  """
  @spec message(Ash.Notifier.Notification.t()) :: Ash.Notifier.Notification.t()
  def message(%{data: %__MODULE__{} = machine} = notification) do
    metadata = Map.drop(machine.__metadata__, [:code, :key])
    kept = %{machine | __metadata__: metadata, code_hash: nil, key_hash: nil}
    %{notification | data: kept, changeset: nil}
  end
end
