# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubOAuthCode do
  @moduledoc """
  An authorization code of the MCP hub's OAuth sign-in (#175): what the consent page hands an
  agent once its person approved, to exchange at `POST /oauth/token` with the PKCE verifier it
  started with. It is bound to one person, one agent, one site, one scope and one address to go
  back to, lives ten minutes and is spent once (`:consume`, an atomic update).

  Only the OAuth server writes or reads these rows (`MishkaAutomation.Hub.OAuth`); an expired one
  is removed by the library's own expunger.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication.Oauth2Server.AuthorizationCodeResource]

  postgres do
    table "mishka_automation_hub_oauth_codes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :delete
      reference :client, on_delete: :delete
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:user_id], all_tenants?: true
      index [:client_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :create do
      description "The consent page's code, once its person approved."

      accept [
        :client_id,
        :user_id,
        :redirect_uri,
        :code_challenge,
        :scope,
        :resource_uri,
        :expires_at
      ]
    end

    update :consume do
      description "Spends the code at the token address; a second use is refused."
      accept []
      validate absent(:consumed_at), message: "code already used"
      change atomic_update(:consumed_at, expr(now()))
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
    uuid_v7_primary_key :id

    attribute :client_id, :uuid_v7, allow_nil?: false, public?: true
    attribute :user_id, :uuid, allow_nil?: false, public?: true
    attribute :redirect_uri, :string, allow_nil?: false, public?: true
    attribute :code_challenge, :string, allow_nil?: false, public?: true, sensitive?: true
    attribute :scope, :string, allow_nil?: false, public?: true
    attribute :resource_uri, :string, allow_nil?: false, public?: true
    attribute :expires_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :consumed_at, :utc_datetime_usec, public?: true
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
end
