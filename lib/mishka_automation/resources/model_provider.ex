# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ModelProvider do
  @moduledoc """
  One model provider of a site (`docs/ai.md`, ADR 0042): "Anthropic", "Our gateway". Its `kind` is
  the key of a provider plugin on `"automation:models"` (`MishkaAutomation.Plugins`, kind
  `:model_providers`), which says what its address speaks and where its models come from. Its key
  is not kept here: a key is a connection of the site (`MishkaAutomation.ModelProviderKey`), and
  its models are `MishkaAutomation.Model` rows.

    * `slug` is its address (`/automation/settings/providers/<slug>`), made from its name when it
      is saved (`anthropic`, then `anthropic-2`) and kept on a rename.
    * `base_url` is where its calls go; nil is the kind's own address. `wire` is what that address
      speaks, the kind's own unless the kind takes another (an OpenAI-compatible address may speak
      the Anthropic Messages wire).
    * `embeds_url` is where it turns text into vectors, for search by meaning, when that is another
      address: on the host of its own address, since its key goes to no other. Nil: the one known
      for the service, else its own (`MishkaAutomation.AI.Provider.embeds_at/1`).
    * `headers` are extra headers of every call (a gateway's user agent, a region), never a secret:
      a name that carries one (`authorization`, `x-api-key`, `cookie`) is refused.
      `session_header` names a header that carries a stable id of each conversation, for a gateway
      that needs one; nil when none is needed.
    * `state` reads `turned_off` (`turned_off_at`, with its `turned_off_reason`), `connected` (it
      has what its kind needs: a key, an address, or both) or `not_connected`.
    * `unattended` off keeps it from runs that start by themselves.
    * `limits` are its requests and tokens a minute, its monthly cap in dollars (0: none of its
      own), what happens at the cap, how long a call may take in seconds and how many times a
      failed call is tried again, one guarded_struct (`limits/1` reads them with their defaults).
    * `conformance_at` is when its last conformance test passed (#263): every model it tested
      passed. `testing_at` is when a test was asked that has not ended (`tested_by_id` who asked),
      `last_test` how the last one ended (`outcome`, `sentence`, `tested`, `passed`, `ended_at`).

  "Test it" is `:test` (a site admin) or `:master_test` (a master): it refuses a provider turned
  off, not connected or being tested, and queues the `:conform` job, which fires
  `"automation:models:test"` where the AI plugin runs the conformance test
  (`Changes.ModelProviderTest`, `Changes.ModelProviderConform`). The job's own actions
  (`:conform`, `:conform_failed`, `:tested`, `:engine_read`) are no person's.

  A person holding the Automation settings area of the site makes, changes and removes one
  (`:create`, `:update` with `turned_off` and a `reason`, `:destroy`); a master on any site
  (`:master_create` with the site in `site_id`, `:master_update`, `:master_destroy`, and
  `:master_read`, `:master_by_slug` across sites). A person who may build workflows reads them. One
  whose model a job or an AI step uses is not removed (`Validations.ModelUnused`, which names them), nor one
  that Knowledge embeds, reranks or writes voice notes out with until Knowledge has another
  (`Validations.KnowledgeUnused`, which names the space). Its usage rows stay: they name it by its id.

  ## Real time

  Every write is announced on `automation:model_provider:created|updated|destroyed` and
  `automation:model_provider:<site_id>:…`, and as the core's resource events
  (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub, MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook],
    extensions: [AshOban, GuardedStruct.AshResource]

  require Ash.Query

  alias MishkaAutomation.Resources.{Calculations, Changes}
  alias MishkaAutomation.Resources.Validations.{KnowledgeUnused, ModelUnused}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @writers
  @setup [
    :name,
    :base_url,
    :embeds_url,
    :wire,
    :unattended,
    :limits,
    :headers,
    :session_header
  ]
  @system [:cap_told, :conformed, :conform, :conform_failed, :tested, :engine_read]
  @stale_seconds 900
  @limits %{
    "rpm" => 600,
    "tpm" => 400_000,
    "cap" => 0,
    "at_cap" => "fallback",
    "timeout" => 120,
    "tries" => 2
  }

  postgres do
    table "mishka_automation_model_providers"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end
  end

  oban do
    triggers do
      trigger :conform do
        action :conform
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not is_nil(testing_at))
        queue(:automation)
        scheduler_cron(false)
        lock_for_update?(false)
        max_attempts(1)
        on_error :conform_failed
        worker_module_name(MishkaAutomation.ModelProvider.Workers.Conform)
        scheduler_module_name(MishkaAutomation.ModelProvider.Schedulers.Conform)
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, not_empty, max_len=60])"

    field :base_url, :string, derives: "sanitize(trim) validate(optional=[string, max_len=2048])"

    field :embeds_url, :string,
      derives: "sanitize(trim) validate(optional=[string, max_len=2048])"

    field :session_header, :string,
      derives:
        "sanitize(trim, downcase) validate(optional=[string, not_empty, max_len=80, regex=^[a-z0-9][a-z0-9-]*$])"

    dynamic_field :headers,
      doc: "Extra headers of every call, by name; never a secret (`Changes.ModelProviderSetup`)."

    sub_field :limits, :map, authorized_fields: true do
      field :rpm, :integer,
        default: 600,
        derives: "validate(integer, min_len=1, max_len=100000)"

      field :tpm, :integer,
        default: 400_000,
        derives: "validate(integer, min_len=1000, max_len=100000000)"

      field :cap, :integer, default: 0, derives: "validate(integer, min_len=0, max_len=100000)"

      field :at_cap, :string,
        default: "fallback",
        derives: "sanitize(trim) validate(enum=String[fallback::stop::ask])"

      field :timeout, :integer,
        default: 120,
        derives: "validate(integer, min_len=5, max_len=900)"

      field :tries, :integer, default: 2, derives: "validate(integer, min_len=0, max_len=5)"
    end

    sub_field :last_test, :map, authorized_fields: true do
      field :outcome, :string,
        enforce: true,
        derives: "validate(enum=String[passed::failed::stopped])"

      field :sentence, :string, enforce: true, derives: "validate(string, max_len=600)"
      field :tested, :integer, default: 0, derives: "validate(integer, min_len=0)"
      field :passed, :integer, default: 0, derives: "validate(integer, min_len=0)"
      field :ended_at, :string, enforce: true, derives: "validate(datetime)"
    end
  end

  actions do
    read :read do
      description "The model providers of one site."
      primary? true
      pagination keyset?: true, required?: false, countable: true
    end

    read :master_read do
      description "The model providers of every site, oldest first: a master on All sites."
      multitenancy :bypass
      prepare build(sort: [inserted_at: :asc])
      pagination keyset?: true, required?: false, countable: true
      validate {TenantContext, require_master: true}
    end

    read :engine_read do
      description "The `:conform` job's read: every site's providers when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :by_slug do
      description "One model provider of the site by its slug: its page's address."
      get_by [:slug]
    end

    read :master_by_slug do
      description "The model providers of any site with this slug, of the site `site_id` when given: a master's page."
      multitenancy :bypass

      argument :slug, :string, allow_nil?: false
      argument :site_id, :uuid

      filter expr(slug == ^arg(:slug))

      prepare fn query, _context ->
        case Ash.Query.get_argument(query, :site_id) do
          nil -> query
          site_id -> Ash.Query.filter(query, site_id == ^site_id)
        end
      end

      validate {TenantContext, require_master: true}
    end

    create :create do
      description "Adds a model provider to the person's own site, of a kind a provider plugin offers."
      primary? true
      allow_post_action_authorization? true
      accept [:kind | @setup]
      validate {TenantContext, require_master: false}
      change Changes.ModelProviderSetup
      change {MishkaSlug.Change, from: :name, into: :slug, unique_suffix: true}
      change Changes.ModelProviderSlug
    end

    create :master_create do
      description "Adds a model provider to the site a master picks, of a kind a provider plugin offers."
      allow_post_action_authorization? true
      accept [:kind, :site_id | @setup]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.ModelProviderSetup
      change {MishkaSlug.Change, from: :name, into: :slug, unique_suffix: true}
      change Changes.ModelProviderSlug
    end

    update :update do
      description "Changes a model provider of the person's own site; `turned_off` turns it off with a reason, or on again."
      primary? true
      require_atomic? false
      accept @setup

      argument :turned_off, :boolean,
        description: "Off: the jobs that use its models use their fallback until it is on again."

      argument :reason, :string do
        constraints max_length: 500
        description "Why it is turned off, kept with it."
      end

      validate {TenantContext, require_master: false}
      change Changes.ModelProviderSetup
      change {Changes.CloseCapCard, told: :cap_told_for, key: "provider_id"}
      change {Changes.ReleaseBudgetHeld, changing: :limits}
    end

    update :master_update do
      description "Changes a model provider of any site: a master. `turned_off` turns it off with a reason, or on again."
      require_atomic? false
      accept @setup
      multitenancy :bypass

      argument :turned_off, :boolean,
        description: "Off: the jobs that use its models use their fallback until it is on again."

      argument :reason, :string do
        constraints max_length: 500
        description "Why it is turned off, kept with it."
      end

      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.ModelProviderSetup
      change {Changes.CloseCapCard, told: :cap_told_for, key: "provider_id"}
      change {Changes.ReleaseBudgetHeld, changing: :limits}
    end

    update :cap_told do
      description "Marks the month people were told in that its cap is reached: the budget gate, once a month."
      accept [:cap_told_for]
    end

    update :conformed do
      description "Keeps when its conformance test last passed: the test's own (#263)."
      change set_attribute(:conformance_at, &DateTime.utc_now/0)
    end

    update :test do
      description "Asks its conformance test (\"Test it\"): one small call per feature for each of its models that is on, run in the background."
      require_atomic? false
      accept []

      argument :models, {:array, :uuid},
        description:
          "The model rows to test, such as a model just added; none: every model that is on."

      validate {TenantContext, require_master: false}
      change Changes.ModelProviderTest
    end

    update :master_test do
      description "Asks the conformance test of a provider of any site (\"Test it\"): a master."
      require_atomic? false
      accept []

      argument :models, {:array, :uuid},
        description:
          "The model rows to test, such as a model just added; none: every model that is on."

      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.ModelProviderTest
    end

    update :conform do
      description "The `:conform` job: runs the conformance test through `\"automation:models:test\"` and ends it."
      require_atomic? false
      transaction? false
      accept []
      change Changes.ModelProviderConform
    end

    update :conform_failed do
      description "The `:conform` job's `on_error`: ends a test that raised, and says so."
      require_atomic? false
      accept []
      change {Changes.ModelProviderConform, failed: true}
    end

    update :tested do
      description "Keeps how its conformance test ended, and when it last passed: the test's own."
      require_atomic? false
      accept [:last_test]

      argument :passed, :boolean,
        allow_nil?: false,
        description: "Every model it tested passed."

      change set_attribute(:testing_at, nil)
      change set_attribute(:testing_models, nil)

      change fn changeset, _context ->
        case Ash.Changeset.get_argument(changeset, :passed) do
          true ->
            Ash.Changeset.force_change_attribute(changeset, :conformance_at, DateTime.utc_now())

          false ->
            changeset
        end
      end
    end

    destroy :destroy do
      description "Removes a model provider of the person's own site, that no job, AI step or Knowledge setting uses, with its models and its keys' links (the connections stay)."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate ModelUnused
      validate KnowledgeUnused
      change {Changes.CloseCapCard, key: "provider_id"}
      change Changes.ReleaseBudgetHeld
    end

    destroy :master_destroy do
      description "Removes a model provider of any site that nothing uses: a master. Its connections stay."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ModelUnused
      validate KnowledgeUnused
      change {Changes.CloseCapCard, key: "provider_id"}
      change Changes.ReleaseBudgetHeld
    end
  end

  policies do
    bypass [
      action([:cap_told, :conform, :conform_failed, :engine_read]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    policy action(@system) do
      forbid_if always()
    end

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
    prefix "automation:model_provider"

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

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 60, trim?: true, allow_empty?: false
      description "What a page calls it."
    end

    attribute :slug, :string do
      allow_nil? false
      public? true
      constraints max_length: 80
      description "Its address, made from its name when it is saved and kept on a rename."
    end

    attribute :kind, :string do
      allow_nil? false
      public? true
      constraints max_length: 80

      description "The key of its provider plugin (`MishkaAutomation.Plugins`, kind `:model_providers`)."
    end

    attribute :base_url, :string do
      public? true
      constraints max_length: 2048, trim?: true
      description "Where its calls go; nil: its kind's own address."
    end

    attribute :embeds_url, :string do
      public? true
      constraints max_length: 2048, trim?: true

      description "Where it turns text into vectors, on the host of its own address; nil: the address known for the service, else its own."
    end

    attribute :wire, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:anthropic, :openai_chat, :openai_responses, :google]
      description "What its address speaks: its kind's own wire unless the kind takes another."
    end

    attribute :turned_off_at, :utc_datetime_usec do
      public? true
      description "When it was turned off; nil while it is on."
    end

    attribute :turned_off_reason, :string do
      public? true
      constraints max_length: 500
      description "Why it was turned off, in the words of who turned it off."
    end

    attribute :unattended, :boolean do
      allow_nil? false
      public? true
      default true
      description "Runs that start by themselves (a schedule, a webhook, an event) may use it."
    end

    attribute :limits, :map do
      allow_nil? false
      public? true
      default %{}

      description "Its limits (`limits/1`): requests and tokens a minute, the monthly cap, what happens at it, a call's time and its tries."
    end

    attribute :headers, :map do
      allow_nil? false
      public? true
      default %{}
      description "Extra headers of every call, by name; never a secret."
    end

    attribute :session_header, :string do
      public? true
      constraints max_length: 80

      description "The header that carries a stable id of each conversation, for a gateway that needs one; nil when none."
    end

    attribute :conformance_at, :utc_datetime_usec do
      public? true
      description "When its last conformance test passed; nil: not yet."
    end

    attribute :testing_at, :utc_datetime_usec do
      public? true
      description "When a conformance test was asked that has not ended; nil: none is running."
    end

    attribute :testing_models, {:array, :uuid} do
      public? true

      description "The model rows the running conformance test is limited to (a model just added); nil: every model that is on."
    end

    attribute :tested_by_id, :uuid do
      public? true

      description "Who asked the running or the last conformance test; its calls count against them."
    end

    attribute :cap_told_for, :date do
      description "The first day of the month people were last told in that its monthly cap is reached."
    end

    attribute :last_test, :map do
      public? true

      description "How its last conformance test ended: `outcome`, `sentence`, `tested`, `passed`, `ended_at`; nil: never tested."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
    end

    has_many :keys, MishkaAutomation.ModelProviderKey do
      destination_attribute :provider_id
      public? true
      sort order: :asc

      description "Its keys: the site's connections it signs in with, in the order they are tried."
    end

    has_many :models, MishkaAutomation.Model do
      destination_attribute :provider_id
      public? true
      sort inserted_at: :asc
      description "Its models a job may pick."
    end
  end

  calculations do
    calculate :state, :atom, Calculations.ModelProviderState do
      public? true
      constraints one_of: [:connected, :not_connected, :turned_off]
      description "Connected (it has what its kind needs), not connected, or turned off."
    end
  end

  aggregates do
    count :key_count, :keys do
      public? true
      multitenancy :bypass
      description "How many keys it has."
    end
  end

  identities do
    identity :slug_in_site, [:slug]
  end

  @doc "The permission names whose holders set up a site's model providers."
  @spec writers() :: [String.t()]
  def writers, do: @writers

  @doc """
  The limits of `provider` with string keys, each left out filled with its default: `rpm`, `tpm`,
  `cap`, `at_cap`, `timeout` and `tries` (see the moduledoc). A default is its kind's own when its
  provider plugin declares one (`limits:` of `use MishkaAutomation.AI.Provider`), else Automation's.
  """
  @spec limits(map()) :: map()
  def limits(%{limits: limits} = provider) when is_map(limits),
    do:
      provider
      |> defaults()
      |> Map.merge(Map.new(limits, fn {key, value} -> {to_string(key), value} end))

  def limits(provider), do: defaults(provider)

  @doc """
  Fills a limit a provider of `kind` (a row, or a map with `kind`) has not set: its provider plugin's
  own (`limits:`), each left out Automation's (`rpm` 600, `tpm` 400,000, `cap` 0, `at_cap`
  `"fallback"`, `timeout` 120, `tries` 2).
  """
  @spec defaults(map()) :: map()
  def defaults(%{kind: kind}) when is_binary(kind) do
    case MishkaAutomation.Plugins.fetch(:model_providers, kind) do
      {:ok, module} ->
        own = module |> MishkaAutomation.Plugins.values() |> Map.get(:limits) || %{}
        Map.merge(@limits, Map.new(own, fn {key, value} -> {to_string(key), value} end))

      :error ->
        @limits
    end
  end

  def defaults(_provider), do: @limits

  @doc """
  Whether a conformance test of `provider` is running: one was asked (`testing_at`) less than
  fifteen minutes ago. An older one counts as ended, so a job lost with its node never holds
  "Test it" back.
  """
  @spec testing?(map()) :: boolean()
  def testing?(%{testing_at: %DateTime{} = at}),
    do: DateTime.diff(DateTime.utc_now(), at) < @stale_seconds

  def testing?(_provider), do: false

  @doc """
  `provider` as the plain map a provider plugin's callbacks are handed
  (`MishkaAutomation.AI.Provider`): `kind`, `base_url`, `wire`, `headers`, `session_header` and
  `embeds_url`.
  """
  @spec as_map(map()) :: map()
  def as_map(provider),
    do: Map.take(provider, [:kind, :base_url, :wire, :headers, :session_header, :embeds_url])
end
