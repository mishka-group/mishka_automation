# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubOAuthConsent do
  @moduledoc """
  What a person approved for one agent on the MCP hub's consent page (#175): the scopes
  (`mcp:<group>`) they let it ask for, on one site. One row per person and agent, widened when
  they approve more (`:grant`, an upsert). The consent page asks every time all the same
  (`MishkaAutomationWeb.Hub.ConsentController`), so a row is a record of what was approved, never
  a way around the question.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "mishka_automation_hub_oauth_consents"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :delete
      reference :client, on_delete: :delete
    end

    custom_indexes do
      index [:user_id], all_tenants?: true
      index [:client_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :grant do
      description "Keeps what a person approved for an agent, widening what they approved before."
      upsert? true
      upsert_identity :by_user_client
      accept [:user_id, :client_id, :scope]
      change set_attribute(:granted_at, &DateTime.utc_now/0)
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

    attribute :user_id, :uuid, allow_nil?: false, public?: true
    attribute :client_id, :uuid_v7, allow_nil?: false, public?: true
    attribute :scope, :string, allow_nil?: false, public?: true
    attribute :granted_at, :utc_datetime_usec, allow_nil?: false, public?: true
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
    identity :by_user_client, [:user_id, :client_id]
  end
end
