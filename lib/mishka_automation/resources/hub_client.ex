# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubClient do
  @moduledoc """
  One thing that may connect to the MCP hub (#172): an access key (`kind: :key`) or an agent's
  OAuth sign-in (`:agent`, #175). Every client is **one user on one site**: `user_id` is whom it
  acts as, `site_id` the only site it may reach, `group` the only tool group
  (`MishkaAutomation.Hub.Group`) it may use, at `calls_a_minute` at most. `list_mode` is
  how its tools are sent (ADR 0035 point 6): nil, the default, as its MCP says; `:search` or
  `:full` always, whatever its MCP says (`MishkaAutomation.Hub.Group.listed_as/2`).

  ## An access key

  A key of `ash_authentication`'s `api_key` strategy (ADR 0034): `mhub_`, then the base62 of 32
  random bytes and its key row's id, then a checksum (`MishkaAutomation.Hub.Key`), shown once:
  `:issue` and `:master_issue` answer it in the record's metadata, `token`. Its secret is its own
  row, `MishkaAutomation.HubKey` (only a SHA-256, unique), and the client keeps the key's first 12
  letters (`prefix`), so no key can be rebuilt from a stolen row. `HubClient` is the strategy's
  subject (`subject_name :hub_client`, no tokens, no routes); its `keys` are the rows that still
  sign in. Never mount `AshAuthentication.Strategy.ApiKey.Plug` on it: the only door is
  `MishkaAutomation.Hub.Auth`, which also checks revoked, ended, the site and the MCP. Its name is one live key's on its site (`:unique_name`):
  a revoked key leaves its name free, and an agent's sign-in is named apart. It ends `ends_in_days` days after it is made (the site's
  days for a new key unless given, 90 unless set: `MishkaAutomation.Hub.Settings`; never more than
  180), and 14 days before that its maker is told in the bell (the
  `:remind_end` trigger). `:rotate` gives it a new key; the old one stops at once, or keeps
  working for `overlap_minutes` (the site's own unless given, 0 unless set:
  `MishkaAutomation.Hub.Settings.rotate_overlap_minutes/1`, at most 7 days). `:revoke` ends it for
  good, with a reason, and is never undone; its key rows stay, so a later try is still named in
  the call log.

      {:ok, client} =
        MishkaAutomation.HubClient
        |> Ash.Changeset.for_create(:issue, %{name: "ci-read", group: "read", ends_in_days: 90},
          actor: user, tenant: site.id)
        |> Ash.create()

      client.__metadata__.token  #=> "mhub_…" once; the client keeps "mhub_AbCdEfG"

  ## Who may do what

    * `…:automation:hub:keys` makes keys; `…:automation:hub:manage` reads, changes, rotates and
      revokes every client of its own site. A person reads, rotates and revokes their own (the
      user it acts as, or its maker), whatever they still hold.
    * A key acts as its maker, unless the maker holds manage and names another person of the same
      site (`user_id`) who holds no permission the maker lacks
      (`MishkaAutomation.Resources.Validations.HubActsAs`).
    * The new key of a rotate comes back in clear, so the manage area rotates only a key it could
      have made: of a person who holds no permission the actor lacks, never a master's
      (`MishkaAutomation.Resources.Validations.HubActsAs`); a master rotates any. Another group,
      more calls a minute or changing things, on a client follows the same rule, and so does taking
      one of its own rules away or loosening it.
    * A key may change something (`read_only: false`) only when a master or staff of its site
      (anything under `admin:dashboard`) makes or rescopes it; it stays capped by its person's own
      permissions, on every call. Read only is the default
      (`MishkaAutomation.Resources.Validations.HubWrites`).
    * `live_alone` lets it change what is live without asking (ADR 0098, `:trust_live`): off on a new
      key, turned on only with why, by a master or staff of its site who may give the client more
      than it has, for a client that may change things. Turning it off takes the manage area alone.
      Each turn is a line of the activity log. A client that only reads, by its own Read only or its MCP's
      (`MishkaAutomation.Hub.OnlyReads`), cannot have it and loses it.
    * its own rules for agents (#193, `MishkaAutomation.Hub.Rule`), each only a cap, are rows of
      `MishkaAutomation.HubRule` with its id (`MishkaAutomation.Hub.Rules.Row`), each added or
      taken away with why, read from memory when it signs in
      (`MishkaAutomation.Hub.Rules.Kept.of_row/1`); `read_only` is read as one more.
    * A master works on any site: `:master_issue` names it; the other actions take the record's site
      as the tenant (`MishkaCmsCore.Runtime.Resources.Validations.TenantContext` lets a master
      give any).
    * A key is made only on a site that has Automation installed (owner, 2026-12-12).
    * Every key is made on the dashboard, by an admin (owner, 2026-12-13): a site user, a buyer of
      the store included, gets one only as a manager makes it acting as them; there is no page
      where a signed-in visitor makes their own. They read, rotate and revoke it as their own.
    * A key never makes, rotates or revokes a key: the hub has no such tool.

  ## An agent's sign-in

  An agent with no key signs in through the browser (`MishkaAutomation.Hub.OAuth`): its person
  approves it for one group on the consent page, and it gets tokens. Its first call to the hub
  makes its row (`:sign_in`, by the system): `sign_in` is the family of its refresh tokens
  (`MishkaAutomation.HubOAuthToken`'s `chain_id`), `name` the agent's own name, `user_id` and
  `made_by_id` the person who approved it, `group` and `read_only` what they approved. It lasts 90
  days, then its person signs it in again. `:revoke` ends it and every token of its family; a
  family that the OAuth server ended (a refresh token used twice) stops it too, on its next call
  (`MishkaAutomation.Hooks.HubOAuthSignIn`).

  `:sign_in_with_api_key` (the strategy's read, `MishkaAutomation.Hooks.HubKeySignIn`),
  `:by_sign_in`, `:sign_in`, `:touch` and `:note_prefix` are the sign-in's and the key's own
  (`MishkaAutomation.Hub.Auth`), run by the system before an actor exists; no actor may run them,
  nor the strategy's `:get_by_subject`.

  ## Live

  Every change but `:touch` is announced on `automation:hub_clients:<site_id>`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban, AshAuthentication, GuardedStruct.AshResource],
    # The MCP hub page: its Clients table, key form and reads (#181).
    fragments: [
      MishkaAutomation.Resources.Fragments.HubClientAdmin,
      MishkaAutomation.Resources.Fragments.SiteFilter
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.{
    HubEndCards,
    HubEndSignIn,
    HubIssue,
    HubKey,
    HubLeaveEditors,
    HubLiveTrust
  }

  alias MishkaAutomation.Resources.Changes.HubRemind

  alias MishkaAutomation.Resources.Validations.{
    HubActsAs,
    HubGroup,
    HubMayWrite,
    HubOnSite,
    HubSignInPerson,
    HubWrites
  }

  alias MishkaAutomation.Resources.Checks.OwnRow
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @manage ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
  @keys ["admin:dashboard:automation:hub:keys", "admin:api:automation:hub:keys"] ++ @manage
  @system [
    :sign_in_with_api_key,
    :get_by_subject,
    :note_prefix,
    :by_sign_in,
    :sign_in,
    :for_runner,
    :touch,
    :note_app,
    :engine_read,
    :remind,
    :end_at
  ]
  @sign_in_loads [user: [permissions: [:name]]]
  @fields [:name, :group, :calls_a_minute, :list_mode]
  @list_modes [:search, :full]

  postgres do
    table "mishka_automation_hub_clients"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    identity_wheres_to_sql unique_name: "kind = 'key' AND revoked_at IS NULL"

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :delete
      reference :made_by, on_delete: :nilify
    end

    custom_indexes do
      index [:user_id], all_tenants?: true
      index [:made_by_id], where: "made_by_id IS NOT NULL", all_tenants?: true

      index [:ends_at],
        name: "mishka_automation_hub_clients_live_ends_index",
        where: "revoked_at IS NULL AND reminded_at IS NULL",
        all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :remind_end do
        action :remind
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                kind == :key and is_nil(revoked_at) and is_nil(reminded_at) and
                  ends_at > now() and ends_at <= from_now(14, :day)
              )

        queue(:automation)
        scheduler_cron("17 * * * *")
        lock_for_update?(false)
        max_attempts(3)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.HubClient.Workers.RemindEnd)
        scheduler_module_name(MishkaAutomation.HubClient.Schedulers.RemindEnd)
      end
    end
  end

  authentication do
    subject_name :hub_client

    # TODO: drop once ash_authentication ships team-alembic/ash_authentication#1282: tokens stay
    # off, the resource is named only so a person's sign-out passes over the key clients.
    tokens do
      token_resource MishkaCmsCore.Accounts.Token
    end

    strategies do
      api_key do
        api_key_relationship :keys
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=80)"

    field :revoked_why, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=300])"

    field :scope_why, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=300])"
  end

  actions do
    defaults [:read]

    read :sign_in_with_api_key do
      description "The sign-in's read: the key client of an access key, on any site, with its person and their permissions (`MishkaAutomation.Hooks.HubKeySignIn`)."
      multitenancy :bypass
      argument :api_key, :string, allow_nil?: false, sensitive?: true
      prepare AshAuthentication.Strategy.ApiKey.SignInPreparation
      prepare build(load: @sign_in_loads)
      filter expr(kind == :key)
    end

    read :by_sign_in do
      description "The sign-in's read: the agent of an OAuth sign-in's family on the site, its person read on any site as a master is (`MishkaAutomation.Hooks.HubOAuthSignIn`)."
      get? true
      multitenancy :bypass
      argument :site_id, :uuid, allow_nil?: false
      argument :sign_in, :uuid_v7, allow_nil?: false
      filter expr(site_id == ^arg(:site_id) and sign_in == ^arg(:sign_in))
    end

    read :engine_read do
      description "The `:remind_end` trigger's read: every site's clients when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :issue do
      description "Makes an access key on the person's own site, read only unless staff of the site let it change things; the clear key comes back once in `token`."
      accept [:read_only | @fields]
      argument :user_id, :uuid, description: "Whom it acts as; the maker unless given."

      argument :ends_in_days, :integer,
        constraints: [min: 1, max: 180],
        description:
          "Days until the key ends, at most 180 (6 months): the site's days for a new key unless given (90 unless set)."

      validate {TenantContext, require_master: false}
      validate HubOnSite
      validate HubGroup
      validate HubWrites
      change set_attribute(:kind, :key)
      change HubIssue
      validate HubActsAs
      change HubKey
    end

    create :master_issue do
      description "Makes an access key on the site `site_id`: a master, who may let it change things."
      accept [:site_id, :read_only | @fields]
      argument :user_id, :uuid, description: "Whom it acts as; the maker unless given."

      argument :ends_in_days, :integer,
        constraints: [min: 1, max: 180],
        description:
          "Days until the key ends, at most 180 (6 months): the site's days for a new key unless given (90 unless set)."

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate HubOnSite
      validate HubGroup
      validate HubWrites
      change set_attribute(:kind, :key)
      change HubIssue
      validate HubActsAs
      change HubKey
    end

    create :sign_in do
      description "An agent's row, made by its first call to the hub after its person approved it; again the same row."
      upsert? true
      upsert_identity :unique_sign_in
      upsert_fields [:sign_in]
      accept [:name, :group, :read_only, :sign_in, :oauth_client, :user_id, :made_by_id]
      validate HubSignInPerson
      change set_attribute(:kind, :agent)
      change set_attribute(:ends_at, &__MODULE__.agent_ends_at/0)
    end

    create :for_runner do
      description "Whom the agents a runner starts sign in as (`MishkaAutomation.Coding.Dispatch.Ready.client/1`). It has no key: each of them has a token for its one task."
      accept [:name, :group, :user_id, :made_by_id]
      validate HubSignInPerson
      change set_attribute(:kind, :runner)
      change set_attribute(:read_only, false)
      change set_attribute(:calls_a_minute, 240)
      change set_attribute(:ends_at, &__MODULE__.agent_ends_at/0)
    end

    update :rotate do
      description "Gives a key a new key; the old one stops at once, or after `overlap_minutes`. The new key comes back once in `token`."
      require_atomic? false

      argument :overlap_minutes, :integer,
        constraints: [min: 0, max: 10_080],
        description:
          "Minutes the old key keeps working, at most 10080 (7 days); the site's own unless given (0 unless set): 0 stops it at once."

      validate {TenantContext, require_master: false}
      validate attribute_equals(:kind, :key)
      validate attribute_equals(:revoked_at, nil), message: "A revoked key cannot be rotated."
      validate HubActsAs, before_action?: true
      change HubKey
    end

    update :revoke do
      description "Ends a client for good, with a reason. Never undone."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 300]
      validate {TenantContext, require_master: false}
      validate attribute_equals(:revoked_at, nil), message: "This client is already revoked."
      change filter(expr(is_nil(revoked_at)))
      change set_attribute(:revoked_at, &DateTime.utc_now/0)
      change set_attribute(:revoked_why, arg(:why))
      change HubEndSignIn
      change HubEndCards
      change HubLeaveEditors
    end

    update :change_scope do
      description "Changes a client's group, read only, calls a minute and how its tools are sent, with a reason."
      require_atomic? false
      accept [:group, :read_only, :calls_a_minute, :list_mode]
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 300]
      change get_and_lock_for_update()
      validate {TenantContext, require_master: false}
      validate attribute_equals(:revoked_at, nil), message: "A revoked client cannot be changed."
      validate HubGroup
      validate HubWrites
      validate HubActsAs, before_action?: true, where: changing(:group)

      validate HubActsAs,
        before_action?: true,
        where: [changing(:read_only), attribute_equals(:read_only, false)]

      validate {HubActsAs, raised: :calls_a_minute}, before_action?: true
      change set_attribute(:scope_why, arg(:why))
      change {HubLiveTrust, ends: :only_reads}
    end

    update :trust_live do
      description "Lets a client change what is live on its site without asking first, with a reason, or has it ask again."
      require_atomic? false
      accept [:live_alone]
      argument :why, :string, constraints: [max_length: 300]
      change get_and_lock_for_update()
      validate {TenantContext, require_master: false}
      validate attribute_equals(:revoked_at, nil), message: "A revoked client cannot be changed."

      validate changing(:live_alone),
        message: gettext_noop("It is set so already. Load the page again to see it.")

      validate present(:why),
        where: attribute_equals(:live_alone, true),
        message: gettext_noop("Please say why, in a few words.")

      validate HubMayWrite, before_action?: true, where: attribute_equals(:live_alone, true)
      validate HubWrites, where: attribute_equals(:live_alone, true)
      validate HubActsAs, before_action?: true, where: attribute_equals(:live_alone, true)
      change HubLiveTrust
    end

    update :end_at do
      description "Moves when a client ends, for the machine it is (`MishkaAutomation.Coding.Machines.Client`): now while the machine is unpaired, and back when that is undone."
      accept [:ends_at]
      change filter(expr(is_nil(revoked_at)))
    end

    update :note_prefix do
      description "Writes a new key's first 12 letters, right after `:issue` made its key (`MishkaAutomation.Resources.Changes.HubKey`)."
      accept [:prefix]
    end

    update :touch do
      description "Notes the time a client was last used; the sign-in calls it at most once a minute."
      accept []
      change set_attribute(:last_used_at, &DateTime.utc_now/0)
    end

    update :note_app do
      description "Notes the app an agent says it is when it connects (`MishkaAutomation.Hub.ClientApp`), only when that changed."
      accept [:app]
    end

    update :remind do
      description "Tells the key's maker in the bell that it ends within 14 days, once (`:remind_end`)."
      require_atomic? false
      accept []
      change set_attribute(:reminded_at, &DateTime.utc_now/0)
      change HubRemind
    end
  end

  policies do
    policy action(:sign_in_with_api_key) do
      forbid_if actor_present()
      authorize_if always()
    end

    bypass action(:sign_in_with_api_key) do
      authorize_if AshAuthentication.Checks.AshAuthenticationInteraction
    end

    bypass [action(:remind), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    bypass [action(:engine_read), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {OwnRow, by: [:user_id, :made_by_id]}
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action([:issue, :master_issue]) do
      authorize_if {AccessPermissions, permissions: @keys}
    end

    policy action([:rotate, :revoke]) do
      authorize_if {OwnRow, by: [:user_id, :made_by_id]}
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action([:change_scope, :trust_live]) do
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action_type([:read, :update]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:hub_clients"
    transform &MishkaAutomation.HubClient.message/1

    publish_all :create, [:site_id]
    publish :rotate, [:site_id]
    publish :revoke, [:site_id]
    publish :change_scope, [:site_id]
    publish :trust_live, [:site_id]
    publish :end_at, [:site_id]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :key
      constraints one_of: [:key, :agent, :runner]

      description "`key`: an access key; `agent`: an agent's OAuth sign-in (#175); `runner`: the agents a paired machine starts (#24)."
    end

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 80
    end

    attribute :group, :string do
      allow_nil? false
      public? true
      constraints max_length: 40
      description "The key of the only tool group it may use."
    end

    attribute :read_only, :boolean do
      allow_nil? false
      public? true
      default true
    end

    attribute :live_alone, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether it may change what is live on its site without asking a person first; to publish something, to take it off the site or to delete it still asks."
    end

    attribute :app, :string do
      public? true
      constraints max_length: 80

      description "The app the agent said it is the last time it connected (`clientInfo` of the MCP `initialize`), as a person reads it: \"Claude Code\". Nil until it connects."
    end

    attribute :calls_a_minute, :integer do
      allow_nil? false
      public? true
      default 60
      constraints min: 1, max: 600
    end

    attribute :list_mode, :atom do
      public? true
      constraints one_of: @list_modes

      description "How its tools are sent: nil as its MCP says, `search` (always found by search) or `full` (always the full list)."
    end

    attribute :prefix, :string do
      public? true
      constraints max_length: 16
      description "The key's first 12 letters, to tell keys apart."
    end

    attribute :ends_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :revoked_at, :utc_datetime_usec, public?: true
    attribute :revoked_why, :string, public?: true, constraints: [max_length: 300]
    attribute :scope_why, :string, public?: true, constraints: [max_length: 300]
    attribute :last_used_at, :utc_datetime_usec, public?: true
    attribute :reminded_at, :utc_datetime_usec, public?: true

    attribute :sign_in, :uuid_v7 do
      public? true

      description "An agent's: the family of its OAuth tokens (`chain_id`, or the token's id when it has none)."
    end

    attribute :oauth_client, :string do
      public? true
      constraints max_length: 2000

      description "An agent's: the `client_id` it signed in with (its metadata document's address, or the id it registered)."
    end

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

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
      description "Whom it acts as."
    end

    belongs_to :made_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "Who made it."
    end

    has_many :keys, MishkaAutomation.HubKey do
      destination_attribute :client_id
      filter expr(is_nil(retires_at) or retires_at > now())

      description "The keys that sign in as this client: its current one, and a rotated-away one until it retires."
    end
  end

  identities do
    identity :unique_sign_in, [:sign_in]

    identity :unique_name, [:name] do
      where expr(kind == :key and is_nil(revoked_at))
      message "A key with this name exists."

      description "One live key of a name on a site; a revoked key and an agent's sign-in keep theirs."
    end
  end

  @doc "How a key may choose to send its tools, beside nil (as its MCP says): `search` or `full`."
  @spec list_modes() :: [atom()]
  def list_modes, do: @list_modes

  @doc "When an agent's sign-in made now ends: in 90 days."
  @spec agent_ends_at() :: DateTime.t()
  def agent_ends_at, do: DateTime.add(DateTime.utc_now(), 90, :day)

  @doc "What the key sign-in loads on the client it answers: its person and their permissions' names."
  @spec sign_in_loads() :: keyword()
  def sign_in_loads, do: @sign_in_loads

  @doc "The permission names that make keys (`:issue`, `:master_issue`), on both surfaces."
  @spec keys() :: [String.t()]
  def keys, do: @keys

  @doc "The permission names of the hub's manage area, on both surfaces."
  @spec manage() :: [String.t()]
  def manage, do: @manage

  @doc """
  The PubSub message of a client: its notification with the clear key of a new or rotated key
  taken out, so no page or plugin that follows the clients ever holds it. The key's hash is in
  `MishkaAutomation.HubKey`, which is never on a client's message.
  """
  @spec message(Ash.Notifier.Notification.t()) :: Ash.Notifier.Notification.t()
  def message(%{data: %__MODULE__{} = client} = notification) do
    kept = %{client | __metadata__: Map.delete(client.__metadata__, :token)}
    %{notification | data: kept, changeset: nil}
  end
end
