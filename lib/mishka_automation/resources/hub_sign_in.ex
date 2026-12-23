# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubSignIn do
  @moduledoc """
  One person's sign-in at one outside server of the MCP hub (#183): the OAuth tokens a server that
  needs each person's own account gave them (`MishkaAutomation.HubServer` with `auth: "oauth"`),
  sealed with the core's `MishkaCmsCore.Settings.seal/2`. A person without a row with tokens sees
  none of that server's tools, and a call there runs with their own tokens, never another's.

  It is also the store `AshAi.Mcp.OAuth` keeps its sign-in in progress in
  (`MishkaAutomation.Hub.Servers.OAuthSignIn`): `pending_hash` is the SHA-256 of the sign-in's
  `state` and `sealed_pending` what the callback needs, both cleared when the person comes back.

  One row per person and server (`:unique_person`). The person reads and ends their own; the hub's
  manage area reads and ends every sign-in of its site (One server's Sign-ins tab, "End the
  sign-in"); a master any site's. The rows are written by the sign-in alone (`:keep_token`,
  `:keep_pending`, `:take_pending`, `:forget_token`, by the system).

  Every change is announced on `automation:hub_sign_ins:<site_id>`, with the sealed fields taken out.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    # The sign-ins tables of One server and One person's Agent access (#66, #182).
    fragments: [MishkaAutomation.Resources.Fragments.HubSignInAdmin]

  alias MishkaAutomation.Resources.Checks.OwnRow
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @manage ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
  @system [:keep_token, :keep_pending, :take_pending, :forget_token, :of_people, :by_pending]

  postgres do
    table "mishka_automation_hub_sign_ins"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :server, on_delete: :delete
      reference :user, on_delete: :delete
    end

    custom_indexes do
      index [:server_id], all_tenants?: true
      index [:user_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    read :of_people do
      description "The catalogue's read: the sign-ins with tokens of `user_id` at `server_ids`, by the system."
      argument :user_id, :uuid, allow_nil?: false
      argument :server_ids, {:array, :uuid}, allow_nil?: false

      filter expr(
               user_id == ^arg(:user_id) and server_id in ^arg(:server_ids) and
                 not is_nil(sealed_token)
             )
    end

    read :by_pending do
      description "The OAuth callback's read: the sign-in in progress of a state's digest, on any site, by the system."
      get? true
      multitenancy :bypass
      argument :hash, :string, allow_nil?: false, sensitive?: true
      filter expr(pending_hash == ^arg(:hash))
    end

    create :keep_token do
      description "Keeps a person's tokens at a server, sealed, replacing the ones before."
      upsert? true
      upsert_identity :unique_person
      upsert_fields [:sealed_token, :scope, :expires_at, :updated_at]
      accept [:server_id, :user_id, :scope, :expires_at]
      argument :sealed, :string, allow_nil?: false, sensitive?: true
      change set_attribute(:sealed_token, arg(:sealed))
    end

    create :keep_pending do
      description "Keeps a person's sign-in in progress at a server, sealed, by the digest of its state."
      upsert? true
      upsert_identity :unique_person
      upsert_fields [:pending_hash, :sealed_pending, :updated_at]
      accept [:server_id, :user_id]
      argument :hash, :string, allow_nil?: false, sensitive?: true
      argument :sealed, :string, allow_nil?: false, sensitive?: true
      change set_attribute(:pending_hash, arg(:hash))
      change set_attribute(:sealed_pending, arg(:sealed))
    end

    update :take_pending do
      description "Clears a sign-in in progress once the person came back."
      accept []
      change set_attribute(:pending_hash, nil)
      change set_attribute(:sealed_pending, nil)
    end

    update :touch do
      description "Notes the time a sign-in was last used."
      accept []
      change set_attribute(:last_used_at, &DateTime.utc_now/0)
    end

    destroy :forget_token do
      description "Forgets a person's tokens, by the system (AshAi.Mcp.OAuth's disconnect)."
    end

    destroy :end_sign_in do
      description "Ends a person's sign-in at a server: they stop seeing its tools and sign in again to get them back."
    end
  end

  policies do
    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {OwnRow, by: [:user_id]}
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action(:end_sign_in) do
      authorize_if {OwnRow, by: [:user_id]}
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action(:touch) do
      authorize_if {OwnRow, by: [:user_id]}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:hub_sign_ins"
    transform &MishkaAutomation.HubSignIn.message/1

    publish :keep_token, [:site_id]
    publish :end_sign_in, [:site_id]
    publish :forget_token, [:site_id]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :sealed_token, :string do
      sensitive? true
      description "The person's tokens at the server, sealed; nil until they signed in."
    end

    attribute :scope, :string, public?: true, constraints: [max_length: 2000]
    attribute :expires_at, :utc_datetime_usec, public?: true
    attribute :last_used_at, :utc_datetime_usec, public?: true

    attribute :pending_hash, :string do
      sensitive? true
      constraints max_length: 64
    end

    attribute :sealed_pending, :string, sensitive?: true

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

    belongs_to :server, MishkaAutomation.HubServer, allow_nil?: false, public?: true

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
      description "Whose sign-in it is."
    end
  end

  identities do
    identity :unique_person, [:server_id, :user_id]
    identity :unique_pending, [:pending_hash], all_tenants?: true
  end

  @doc "The PubSub message of a sign-in: its notification with the sealed fields taken out."
  @spec message(Ash.Notifier.Notification.t()) :: Ash.Notifier.Notification.t()
  def message(%{data: %__MODULE__{} = sign_in} = notification),
    do: %{
      notification
      | data: %{sign_in | sealed_token: nil, sealed_pending: nil, pending_hash: nil},
        changeset: nil
    }
end
