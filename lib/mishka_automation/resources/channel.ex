# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channel do
  @moduledoc """
  A chat channel a site admin makes without code (#191): "Team pager" is a connection of the
  site, a path under that connection's address and a body with the placeholders `{{text}}`,
  `{{to}}` and `{{subject}}`. A Send a message step (`MishkaAutomation.StepType.SendMessage`)
  picks it by its `key/1` (`custom.<slug>`, so it never meets a plugin's key) and sends through
  it with the HTTP step's own code, so every guard of that step holds.

    * `connection` is the name of a connection of the same site, of a kind that is sent
      (`MishkaAutomation.ConnectionKind.sent_keys/0`). The secret lives only there: the channel,
      a step's settings, a run and a log hold the connection's name, never its value.
    * `path` is a path under the connection's address (`/v2/messages`), never an address: it
      starts with `/` and holds no `//`, no `..`, no scheme and no placeholder, so a channel can
      never point a signed request at another host. The connection's address is where it goes.
    * `body` is JSON, a template that is filled, never run: a placeholder inside a JSON string
      is escaped when it is filled (`MishkaAutomation.StepType.Helpers.written_body/2`), so a
      message cannot end the string or add a field. Only the three placeholders above are taken.
    * `method` is POST or PUT.
    * `key_header`, when given, says its service honours a key: the name of the header it reads the
      key of a send in (`idempotency-key`), so a send repeated with one key is done once. A step
      through the channel then sends its own key there and is tried again after a failure; with
      none it is tried once (`MishkaAutomation.StepType.SendMessage`).

  "Test it" sends one message through it (`MishkaAutomation.Channel.Trial`), and the workflows that
  hear what its service calls in are `MishkaAutomation.Channel.Listening`'s: a webhook trigger names
  the channel it hears for, by its key, and keeps its own secret and address.

  The checks are `MishkaAutomation.Resources.Validations.ChannelRequest` (one read, of the
  connection, on each save). A channel that a workflow's step sends through is not removed
  (`MishkaAutomation.Resources.Validations.ChannelUnused`, one read of the workflows that name
  it, `MishkaAutomation.Workflow`'s `channels`).

  `slug` is made from its name when it is saved (`MishkaSlug.Change`) and kept on a rename, so a
  step that names the channel keeps working.

  It is listed with the chat platforms of the installed plugins by its provider on
  `"automation:channels"` (`MishkaAutomation.Hooks.CustomChannels`), and in the Settings page's Chat
  channels part in its gervaz table (`MishkaAutomation.Resources.Fragments.ChannelAdmin`).

  Only a person holding the Automation settings area of the site makes, changes or removes one,
  on their own site (`:create`, `:update`, `:destroy`); a master on any site (`:master_create`
  with the site in `site_id`, `:master_update`, `:master_destroy`, and `:master_read`,
  `:master_get` across sites). A person who may build workflows reads them, to pick one in a step.

  ## Real time

  Every write is announced in gervaz's realtime shape: `automation:channel:created|updated|
  destroyed` and `automation:channel:<site_id>:created|updated|destroyed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [GuardedStruct.AshResource],
    fragments: [MishkaAutomation.Resources.Fragments.ChannelAdmin]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Validations.{ChannelRequest, ChannelUnused}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @writers
  @fields [:name, :connection, :method, :path, :body, :key_header, :note]

  postgres do
    table "mishka_automation_channels"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end
  end

  guardedstruct do
    auto_wire true

    field :path, :string, derives: "sanitize(trim) validate(string, not_empty, max_len=512)"
    field :body, :string, derives: "sanitize(trim) validate(string, not_empty, max_len=20000)"

    field :key_header, :string,
      derives: "sanitize(trim, downcase) validate(optional=[string, max_len=64])"

    field :note, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=200])"
  end

  actions do
    read :read do
      description "The channels of one site, newest first."
      primary? true
      pagination keyset?: true, required?: false, countable: true
    end

    read :master_read do
      description "The channels of every site, newest first: a master on All sites."
      multitenancy :bypass
      pagination keyset?: true, required?: false, countable: true
      validate {TenantContext, require_master: true}
    end

    read :master_get do
      description "One channel of any site by id: a master's edit."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :create do
      description "Makes a channel of the person's own site: a connection of it, a path under its address and a body."
      primary? true
      accept @fields
      allow_post_action_authorization? true
      validate {TenantContext, require_master: false}
      validate ChannelRequest
      change {MishkaSlug.Change, from: :name, into: :slug, unique_suffix: true}
    end

    create :master_create do
      description "Makes a channel of the site a master picks: a connection of it, a path under its address and a body."
      accept [:site_id | @fields]
      allow_post_action_authorization? true
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ChannelRequest
      change {MishkaSlug.Change, from: :name, into: :slug, unique_suffix: true}
    end

    update :update do
      description "Changes a channel of the person's own site; its key stays."
      primary? true
      require_atomic? false
      accept @fields
      validate {TenantContext, require_master: false}
      validate ChannelRequest
    end

    update :master_update do
      description "Changes a channel of any site: a master. Its key stays."
      require_atomic? false
      accept @fields
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ChannelRequest
    end

    destroy :destroy do
      description "Removes a channel of the person's own site that no workflow sends through."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate ChannelUnused
    end

    destroy :master_destroy do
      description "Removes a channel of any site that no workflow sends through: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ChannelUnused
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:channel"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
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
      description "Its name, unique in the site whatever its case."
    end

    attribute :slug, :string do
      allow_nil? false
      public? true
      constraints max_length: 60

      description "Made from its name when it is saved and kept on a rename: its key is `custom.<slug>`."
    end

    attribute :connection, :ci_string do
      allow_nil? false
      public? true
      constraints max_length: 40, trim?: true, allow_empty?: false
      description "The name of the site's connection it is sent with, of a kind that is sent."
    end

    attribute :method, :atom do
      allow_nil? false
      public? true
      default :post
      constraints one_of: [:post, :put]
      description "How it is sent: POST or PUT."
    end

    attribute :path, :string do
      allow_nil? false
      public? true
      constraints max_length: 512
      description "The path under the connection's address it is sent to, like /v2/messages."
    end

    attribute :body, :string do
      allow_nil? false
      public? true
      constraints max_length: 20_000

      description ~s(JSON with the placeholders {{text}}, {{to}} and {{subject}}, filled as JSON when a step sends.)
    end

    attribute :key_header, :string do
      public? true
      constraints max_length: 64

      description "The header its service reads the key of a send in, so a repeat with one key is done once; empty when it honours none."
    end

    attribute :note, :string do
      public? true
      constraints max_length: 200
      description "What it is for, in a line."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      public? true
    end
  end

  identities do
    identity :name_in_site, [:name] do
      message "A channel with this name exists."
    end

    identity :slug_in_site, [:slug]
  end

  @prefix "custom."

  @doc """
  The key a step names the channel by: `custom.` and its slug.

      iex> MishkaAutomation.Channel.key(%{slug: "team-pager"})
      "custom.team-pager"
  """
  @spec key(%{required(:slug) => String.t(), optional(atom()) => any()}) :: String.t()
  def key(%{slug: slug}), do: @prefix <> slug

  @doc """
  How a channel is sent, in a line.

      iex> MishkaAutomation.Channel.sent_as(%{method: :post, path: "/v2/messages"})
      "POST /v2/messages"
  """
  @spec sent_as(%{
          required(:method) => atom(),
          required(:path) => String.t(),
          optional(atom()) => any()
        }) :: String.t()
  def sent_as(%{method: method, path: path}),
    do: "#{method |> Atom.to_string() |> String.upcase()} #{path}"

  @doc """
  The slug a key names, or nil for a key that is not a channel's.

      iex> MishkaAutomation.Channel.slug_of("custom.team-pager")
      "team-pager"
      iex> MishkaAutomation.Channel.slug_of("my_chat.room")
      nil
  """
  @spec slug_of(term()) :: String.t() | nil
  def slug_of(@prefix <> slug) when slug != "", do: slug
  def slug_of(_key), do: nil
end
