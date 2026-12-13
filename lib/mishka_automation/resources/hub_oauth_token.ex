# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubOAuthToken do
  @moduledoc """
  A refresh token of the MCP hub's OAuth sign-in (#175). Only its digest is kept (`token_hash`).
  Every refresh gives a new row and marks the old one rotated, in one filtered update
  (`AshAuthentication.Oauth2Server.Changes.RotateRefreshToken`); a rotated token used again ends
  the whole family at once (`:revoke` over every row of its `chain_id`, OAuth 2.1 §4.3.1).

  A family is one sign-in: every access token it gives carries its `chain_id`, which is the
  `sign_in` of the agent's `MishkaAutomation.HubClient`. The hub refuses a token whose family has
  no live row left (`MishkaAutomation.Hooks.HubOAuthSignIn`), so a family that ended, by reuse or
  by revoking the agent, stops every token it gave on the next call.

  Only the OAuth server writes these rows, and the hub reads them for that check.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication.Oauth2Server.RefreshTokenResource]

  postgres do
    table "mishka_automation_hub_oauth_tokens"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :delete
      reference :client, on_delete: :delete
    end

    custom_indexes do
      index [:chain_id]
      index [:user_id], all_tenants?: true
      index [:client_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :issue do
      description "A new refresh token of a sign-in's family."

      accept [
        :id,
        :chain_id,
        :generation,
        :token_hash,
        :client_id,
        :user_id,
        :scope,
        :resource_uri,
        :expires_at
      ]
    end

    update :rotate do
      description "Marks the token rotated to its successor; a token rotated or revoked already is not touched."
      argument :rotated_to_id, :uuid_v7, allow_nil?: false
      accept []
      change AshAuthentication.Oauth2Server.Changes.RotateRefreshToken
    end

    update :revoke do
      description "Ends the token (its whole family is ended row by row)."
      accept []
      change atomic_update(:revoked_at, expr(now()))
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    attribute :id, :uuid_v7 do
      primary_key? true
      allow_nil? false
      default &Ash.UUIDv7.generate/0
      writable? true
      public? true
    end

    attribute :token_hash, :string, allow_nil?: false, public?: true, sensitive?: true
    attribute :client_id, :uuid_v7, allow_nil?: false, public?: true
    attribute :user_id, :uuid, allow_nil?: false, public?: true
    attribute :scope, :string, allow_nil?: false, public?: true
    attribute :resource_uri, :string, allow_nil?: false, public?: true
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :chain_id, :uuid_v7, allow_nil?: false, public?: true
    attribute :generation, :integer, allow_nil?: false, default: 0, public?: true
    attribute :rotated_to_id, :uuid_v7, public?: true
    attribute :rotated_at, :utc_datetime_usec, public?: true
    attribute :revoked_at, :utc_datetime_usec, public?: true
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
      define_attribute? false
      public? true
    end

    belongs_to :client, MishkaAutomation.HubOAuthClient do
      define_attribute? false
      public? true
    end
  end

  identities do
    identity :by_token_hash, [:token_hash]
  end
end
