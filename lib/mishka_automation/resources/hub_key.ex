# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubKey do
  @moduledoc """
  The secret of an MCP hub access key (ADR 0034): one row per key a `MishkaAutomation.HubClient`
  of `kind: :key` holds, made by `ash_authentication`'s `api_key` strategy
  (`AshAuthentication.Strategy.ApiKey.GenerateApiKey`).

  A key reads `mhub_<base62 of 32 random bytes and this row's id>_<base62 of their CRC32>`, about
  78 letters. The row keeps only the SHA-256 of those 48 bytes (`api_key_hash`, unique), so a
  stolen row rebuilds no key; the clear key is in the made row's metadata
  (`plaintext_api_key`) once, and `MishkaAutomation.Resources.Changes.HubKey` hands it on as the
  client's `token`. A key with a wrong CRC or shape is refused before anything is read.

  `retires_at` is nil for a client's current key. A rotate that keeps the old key working for a
  while (`MishkaAutomation.HubClient :rotate`, `overlap_minutes`) sets it on the old row, and the
  strategy's relationship (`HubClient` `keys`) stops finding the row once it has passed.

  No person reads or writes a row here, a master included: only the sign-in
  (`AshAuthentication.Checks.AshAuthenticationInteraction`) and `HubClient`'s own actions, which
  call these inside their own transaction with that context. The rows have no site: they are
  reached only through their client, by primary key, before any tenant is known, and go with it.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "mishka_automation_hub_keys"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :client, on_delete: :delete
    end

    custom_indexes do
      index [:client_id]
    end
  end

  actions do
    defaults [:read, :destroy]

    create :issue do
      description "A new key of a client: the clear key comes back once in `plaintext_api_key`."
      accept [:client_id]

      change {AshAuthentication.Strategy.ApiKey.GenerateApiKey,
              prefix: :mhub, hash: :api_key_hash}
    end

    update :retire do
      description "Lets the key sign in only until `retires_at`."
      accept [:retires_at]
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end

    policy always() do
      access_type :strict
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :api_key_hash, :binary do
      allow_nil? false
      sensitive? true
      description "The SHA-256 of the key's 48 bytes; the key itself is never kept."
    end

    attribute :retires_at, :utc_datetime_usec do
      public? true
      description "When a rotated-away key stops signing in; nil for the client's current key."
    end

    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :client, MishkaAutomation.HubClient do
      allow_nil? false
      attribute_type :uuid_v7
    end
  end

  identities do
    identity :unique_api_key, [:api_key_hash]
  end
end
