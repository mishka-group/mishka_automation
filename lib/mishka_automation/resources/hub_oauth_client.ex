# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubOAuthClient do
  @moduledoc """
  An agent that may ask to sign in to the MCP hub of one site (#175): the OAuth client of
  `ash_authentication_oauth2_server` (`MishkaAutomation.Hub.OAuth`). It names the agent
  (`client_name`, shown on the consent page) and the addresses its codes may go back to
  (`redirect_uris`); it holds no key or secret, because every client is public and proves itself
  with PKCE.

  A client comes in one of two ways, on one site, which its `site_id` keeps:

    * `:register`: the agent registers itself at `POST /oauth/register` (RFC 7591), only on a site
      whose admin opened registration (`MishkaAutomation.Hub.Settings`, off by default);
    * `:register_cimd`: the agent's `client_id` is the https address of its own metadata document
      (OAuth Client ID Metadata Documents, always on), read again on every sign-in and kept here by
      that address. A row of this kind unused for 30 days is removed (`:expunge_expired`, from the
      library's `ClientResource` extension).

  Only the OAuth server itself writes or reads these rows, through the library's own context
  (`AshAuthentication.Checks.AshAuthenticationInteraction`); no person or agent may.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication.Oauth2Server.ClientResource]

  @fields [
    :client_name,
    :redirect_uris,
    :grant_types,
    :response_types,
    :token_endpoint_auth_method,
    :scope
  ]

  postgres do
    table "mishka_automation_hub_oauth_clients"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :register do
      description "An agent registers itself (RFC 7591), on a site whose admin opened registration."
      accept @fields
    end

    create :register_cimd do
      description "An agent's client metadata document, kept by its address and read again on every sign-in."
      upsert? true
      upsert_identity :by_cimd_url
      accept [:cimd_url | @fields]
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

    attribute :client_name, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
    end

    attribute :redirect_uris, {:array, :string} do
      allow_nil? false
      public? true
    end

    attribute :grant_types, {:array, :string}, public?: true
    attribute :response_types, {:array, :string}, public?: true
    attribute :token_endpoint_auth_method, :string, public?: true
    attribute :scope, :string, public?: true

    attribute :cimd_url, :string do
      public? true
      description "The https address of the agent's client metadata document, its `client_id`."
    end

    attribute :last_used_at, :utc_datetime_usec, public?: true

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
  end

  identities do
    identity :by_cimd_url, [:cimd_url]
  end
end
