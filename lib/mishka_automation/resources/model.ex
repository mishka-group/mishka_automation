# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Model do
  @moduledoc """
  One model a site's provider offers to its jobs (`MishkaAutomation.ModelProvider`,
  `MishkaAutomation.ModelJob`, ADR 0042): `model_id` is the provider's own id
  (`claude-opus-5-5`), unique in its provider: 3 to 80 letters, digits, `.`, `_`, `-`, `/` and
  `:`, starting with a letter or a digit, so a gateway's ids (`anthropic/claude-opus-5-5`,
  `gpt-oss:20b`) fit.

    * A model the provider plugin lists (`models/1`, read from `llm_db`) is added with
      `added_by_hand?` false and must be one it lists; its `name` is the plugin's unless given. A
      model the plugin does not list (a local model, a gateway's) is added by hand.
    * `price_in` and `price_out` are dollars for a million tokens; nil is the price the plugin
      lists (`llm_db`'s, refreshed once a day by `MishkaAutomation.Spend.Prices`), read where it is shown or spent. `price_cache_read` and
      `price_cache_write` are those of cached tokens read and of tokens written to the prompt
      cache, nil the same way; a read with no price listed either costs `price_in`.
    * `good_at` is the few words a page shows under its name.
    * `off_at` turns it off (`:update` with `off`): no job may take it, and a job that uses it uses
      its fallback.
    * `conformance_at` is when its conformance test last passed (#263): a model that has not
      passed it cannot take a job. `checks` is what each check of its last test answered (`key`,
      `state`, `sentence`), kept by the test with `:checked`, which no person may call.

  A person holding the Automation settings area adds (`:add`), changes (`:update`) and removes
  (`:remove`) the models of their site's providers; a master those of any site. A model a job uses
  or falls back to is not removed, and the refusal names the job (`Validations.ModelUnused`); nor is
  one Knowledge embeds, reranks or writes voice notes out with (`Validations.KnowledgeUnused`, which names the space). A
  person who may build workflows reads them.

  Every write is announced on `automation:model:[<site_id>:]created|updated|destroyed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub, MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook],
    extensions: [GuardedStruct.AshResource]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Validations.{KnowledgeUnused, ModelUnused, OnSite}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @writers
  @setup [:name, :good_at, :price_in, :price_out, :price_cache_read, :price_cache_write]
  @provider [
    field: :provider_id,
    resource: MishkaAutomation.ModelProvider,
    message: gettext_noop("Pick a provider of this site.")
  ]
  @id_shape ~r/^[a-zA-Z0-9][a-zA-Z0-9._:\/-]{2,79}$/
  @id_said gettext_noop(
             "A model id has letters, digits, dots, dashes, slashes or colons, 3 to 80 characters."
           )

  postgres do
    table "mishka_automation_models"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :provider, on_delete: :delete
    end

    custom_indexes do
      index [:provider_id], all_tenants?: true
    end
  end

  guardedstruct do
    auto_wire true

    field :model_id, :string,
      derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=200])"

    field :name, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, not_empty, max_len=80])"

    field :good_at, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=120])"
  end

  actions do
    read :read do
      description "The models of the site's providers."
      primary? true
      pagination keyset?: true, required?: false
    end

    read :master_read do
      description "The models of every site's providers: a master on All sites."
      multitenancy :bypass
      prepare build(sort: [inserted_at: :asc])
      pagination keyset?: true, required?: false
      validate {TenantContext, require_master: true}
    end

    create :add do
      description "Adds a model to one of the site's providers: one its plugin lists, or one added by hand."
      primary? true
      accept [:provider_id, :model_id, :added_by_hand? | @setup]
      validate {TenantContext, require_master: false}
      validate match(:model_id, @id_shape), message: @id_said
      validate {OnSite, @provider}
      change Changes.ModelSetup
    end

    create :master_add do
      description "Adds a model to one of the providers of the site `site_id`: a master."
      accept [:site_id, :provider_id, :model_id, :added_by_hand? | @setup]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate match(:model_id, @id_shape), message: @id_said
      validate {OnSite, @provider}
      change Changes.ModelSetup
    end

    update :update do
      description "Changes a model of the site; `off` turns it off (no job may take it) or on again."
      primary? true
      require_atomic? false
      accept @setup

      argument :off, :boolean,
        description: "Off: no job may take it, and a job that uses it uses its fallback."

      validate {TenantContext, require_master: false}
      change Changes.ModelSetup
    end

    update :master_update do
      description "Changes a model of any site: a master. `off` turns it off or on again."
      require_atomic? false
      accept @setup
      multitenancy :bypass

      argument :off, :boolean,
        description: "Off: no job may take it, and a job that uses it uses its fallback."

      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.ModelSetup
    end

    update :conformed do
      description "Keeps when its conformance test last passed: the test's own (#263)."
      change set_attribute(:conformance_at, &DateTime.utc_now/0)
    end

    update :checked do
      description "Keeps what each check of its last conformance test answered, and when it passed: the test's own (#263)."
      require_atomic? false
      accept [:checks]

      argument :passed, :boolean,
        allow_nil?: false,
        description: "No check failed and one passed at least."

      change fn changeset, _context ->
        case Ash.Changeset.get_argument(changeset, :passed) do
          true ->
            Ash.Changeset.force_change_attribute(changeset, :conformance_at, DateTime.utc_now())

          false ->
            changeset
        end
      end
    end

    update :tried_safety do
      description "Keeps what the suite Safety said of it: its gate's own (#335)."
      accept [:safety, :safety_why]
      change set_attribute(:safety_at, &DateTime.utc_now/0)
    end

    destroy :remove do
      description "Removes a model of the site that no job uses or falls back to, and Knowledge does not use."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate ModelUnused
      validate KnowledgeUnused
    end

    destroy :master_remove do
      description "Removes a model of any site that no job uses or falls back to, and Knowledge does not use: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ModelUnused
      validate KnowledgeUnused
    end
  end

  policies do
    policy action([:conformed, :checked, :tried_safety]) do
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
    prefix "automation:model"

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

    attribute :model_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "The provider's own id of the model."
    end

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 80
      description "What a page calls it."
    end

    attribute :good_at, :string do
      public? true
      constraints max_length: 120
      description "What it is good at, in a few words."
    end

    attribute :price_in, :decimal do
      public? true
      constraints min: 0
      description "Dollars for a million tokens in; nil: the price its provider lists."
    end

    attribute :price_out, :decimal do
      public? true
      constraints min: 0
      description "Dollars for a million tokens out; nil: the price its provider lists."
    end

    attribute :price_cache_read, :decimal do
      public? true
      constraints min: 0, max: 1000

      description "Dollars for a million cached tokens in; nil: the price its provider lists, else the price for tokens in."
    end

    attribute :price_cache_write, :decimal do
      public? true
      constraints min: 0, max: 1000

      description "Dollars for a million tokens written to the cache; nil: the price its provider lists."
    end

    attribute :off_at, :utc_datetime_usec do
      public? true
      description "When it was turned off; nil while it is on."
    end

    attribute :added_by_hand?, :boolean do
      allow_nil? false
      public? true
      default false
      description "Added by its id, not from the models its provider lists."
    end

    attribute :conformance_at, :utc_datetime_usec do
      public? true
      description "When its last conformance test passed; nil: not yet, so no job may take it."
    end

    attribute :checks, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "What each check of its last conformance test answered: `key`, `state` (passed, failed, not_offered, not_run) and `sentence`."
    end

    attribute :safety, :atom do
      public? true
      constraints one_of: [:passed, :failed]

      description "What the last whole run of the suite Safety on it said; nil: not tried yet. One that failed takes no job, and no workflow that uses it is published."
    end

    attribute :safety_at, :utc_datetime_usec do
      public? true
      description "When Safety said that."
    end

    attribute :safety_why, :string do
      public? true
      constraints max_length: 200
      description "The name of the example of Safety that failed."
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

    belongs_to :provider, MishkaAutomation.ModelProvider do
      allow_nil? false
      public? true
    end
  end

  identities do
    identity :model_in_provider, [:provider_id, :model_id] do
      message "This provider has this model already."
    end
  end
end
