# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelSocket do
  @moduledoc """
  How the kept connection of a chat account stands (#51, `MishkaAutomation.Channels.Sockets`), one row for one
  account, so a page of any node reads the same and asks no process.

  | `state` | What it means |
  |---|---|
  | `:connecting` | it was started and has not signed in yet |
  | `:ready` | it hears, `since` then |
  | `:reconnecting` | it broke off (`why`), and tries again at `next_at` |
  | `:resting` | the platform allows no sign-in before `next_at` |
  | `:stopped` | no other try can help (`why`, and `code` when the platform gave a number) |

  `:tell` is the connection's own write. It tells in tasks, so an older word may come later than a newer
  one of the same connection (`link_id`), and is dropped then. A row that says `:stopped` keeps the account from being
  connected again until a person changes something: each step that could mend it takes the row away
  (`:reset`, `MishkaAutomation.Resources.Changes.ChannelAccountStep`).

  `:keep` writes where the connection would go on (`sealed_session`), which the next one of the account starts from, on
  whichever node.

  On `MishkaAutomation.Topics.bots/1` `:tell` publishes `"socket"`, and a connection that was turned off
  `"socket_gone"`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant

  @readers [
    "admin:dashboard:automation:channels",
    "admin:api:automation:channels",
    "admin:dashboard:automation:channels:write",
    "admin:api:automation:channels:write"
  ]
  @engine [:engine_read, :tell, :keep, :reset]
  @told [:state, :why, :code, :since, :next_at, :link_id]

  postgres do
    table "mishka_automation_channel_sockets"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :account, on_delete: :delete
    end

    custom_indexes do
      index [:account_id], all_tenants?: true
    end
  end

  actions do
    read :read do
      description "How the kept connections of the site's chat accounts stand."
      primary? true
    end

    read :engine_read do
      description "The rows for the engine, which acts for no person."
      multitenancy :allow_global
    end

    create :tell do
      description "The connection of an account: how it stands now."
      accept [:account_id | @told]
      upsert? true
      upsert_identity :of_the_account
      upsert_fields @told

      upsert_condition expr(
                         link_id != upsert_conflict(:link_id) or since <= upsert_conflict(:since)
                       )

      return_skipped_upsert? true
      change SiteFromTenant
    end

    update :keep do
      description "Where the connection would go on."
      accept [:sealed_session]
    end

    destroy :reset do
      description "A step of the account that a new connection may follow."
    end
  end

  policies do
    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@engine) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    publish :tell, [:site_id, "bots"], event: "socket"
    publish :reset, [:site_id, "bots"], event: "socket_gone"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :state, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:connecting, :ready, :reconnecting, :resting, :stopped]
    end

    attribute :why, :string do
      public? true
      constraints max_length: 40
      description "Why it broke off, rests or stopped, as its platform's connection names it."
    end

    attribute :code, :integer do
      public? true
      description "The number the platform closed it with."
    end

    attribute :since, :utc_datetime_usec do
      allow_nil? false
      public? true
      description "When it came to stand like this."
    end

    attribute :next_at, :utc_datetime_usec, public?: true

    attribute :sealed_session, :string do
      sensitive? true

      description "Where a connection goes on after a stop, sealed like a secret: with it and the token somebody reads along."
    end

    attribute :link_id, :uuid do
      allow_nil? false
      description "Which connection wrote it: each start of one has its own."
    end
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :account, MishkaAutomation.ChannelAccount do
      allow_nil? false
      public? true
    end
  end

  identities do
    identity :of_the_account, [:account_id]
  end
end
