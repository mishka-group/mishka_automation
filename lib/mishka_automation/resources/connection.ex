# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection do
  @moduledoc """
  A named credential of one site (#31, Connections): "Warehouse API" is saved once, with the
  address it may be sent to, how it signs in and its secret, and a step picks it by its name
  (`MishkaAutomation.StepType.Http`). The secret is sealed when it is saved and is never shown
  again: a draft, a version, a run's input or output, a step's log, the journal, an export and a
  template hold only the connection's name.

    * `kind` is a `MishkaAutomation.ConnectionKind` (`MishkaAutomation.Plugins`, kind
      `:connection_kinds`), so another extension adds its own way to sign in. `options` keeps what
      the kind keeps beside the secret (a header's name, an account's name), built with the kind's
      own `settings/0`.
    * `base_url` is where it may be sent: a step's request with this connection goes to that host
      and nowhere else, and a step may give only the path (`/orders`). A kind that is never sent (a
      webhook secret) keeps none.
    * `sealed_secret` is the secret sealed with the endpoint's `secret_key_base`, as the core seals
      a `:secret` setting (`MishkaAutomation.Connections`). It is never public and no action
      returns it opened. `:update` without a `secret` keeps the one saved: a secret can be
      replaced, never read.
    * `health` reads `paused` (switched off), `ended` (its end date passed), `refused` (the other
      side refused it the last time: 401 or 403), `failed` (its last test got no answer to go by,
      `failed_why`), `ends_soon` (it ends within 7 days), `untested` (nothing took its secret yet)
      or `ok` (a test or a step's call was taken, `taken_at`).

  `slug` is its address (`/automation/settings/connections/<slug>`): made from its name when it is
  saved (`MishkaSlug.Change`, `warehouse-api`, then `warehouse-api-2` when the site has that one),
  unique in its site and kept when it is renamed, so a link to it never breaks. `:by_slug` reads it
  in a site; `:master_by_slug` in the site a master's link names (`?site=`).

  Every person's action leaves an entry in its history (`MishkaAutomation.ConnectionChange`,
  `MishkaAutomation.Resources.Changes.ConnectionHistory`): added, secret replaced, settings
  changed, tested, paused, resumed, removed, each with who, when and the `reason` an update or a
  destroy was given. Created with `check: true` it is tested before it is saved
  (`MishkaAutomation.Resources.Changes.TestConnection`): a refused or failed check saves nothing
  and says why under its secret. A new secret given to `:update` with `check: true` ("Seal it and
  test") is sealed and then tested the same way, and the history keeps both; a refused or failed
  check keeps the new secret, as it is what the person gave, and marks the connection refused on a
  401 or 403, so the page says plainly that the check failed and why.

  A secret that ends soon can be reminded of: `:remind_me` (`:master_remind_me`) keeps a reminder
  for the person who asks, `:forget_reminder` takes it back, and every minute the `:remind` trigger
  sends the notes whose time has come (`MishkaAutomation.Resources.Changes.ConnectionRemind`).

  Only a person holding the Automation settings area of the site makes, changes or removes one,
  on their own site (`:create`, `:update`, `:destroy`); a master on any site (`:master_create`
  with the site in `site_id`, `:master_update`, `:master_destroy`, and `:master_read`,
  `:master_get` across sites). A person who may build workflows reads the names, to pick one. The engine writes the last use
  through `:used`, which no person may call.

  ## Who may use it

  A connection belongs to its site, as it always did; "Who may use it" only narrows which of the
  site's workflows may use it. `who` is `:site` (everyone on the site, the default, so a connection
  saved before it existed changes nothing), `:projects` (the workflows of `project_ids`, projects of
  the same site, `MishkaAutomation.Resources.Validations.ConnectionUsers`) or `:owner` (only the
  workflows of the person who added it, `owner`). `unattended` off keeps it from runs that start
  by themselves (a schedule, a webhook, an event, a signal); `calls_per_minute` holds the calls
  over that many in a minute. All are obeyed where a step opens it
  (`MishkaAutomation.Resources.Actions.Sign`). `test_after_save` tests it once on each save
  (`MishkaAutomation.Resources.Changes.TestConnection`) and `warn_days` keeps its reminder that many
  days before it ends (`MishkaAutomation.Resources.Changes.ConnectionWarn`).

  ## While it is refused, workflows skip their runs

  A workflow whose runs were refused this connection too many times in a row skips its runs
  (ADR 0020, `MishkaAutomation.Connection.Skips`); `skipping_since` says since when it skips
  some. `:skipping` and `:working` are the engine's. A passed test, a new secret and a change of
  "Who may use it" make it work again (`MishkaAutomation.Resources.Changes.ConnectionSkips`), and
  while it skips runs the `:try_again` trigger tests it every 15 minutes (`tried_at`), as "Test
  it" does; when the other side takes it, the runs start again.

  ## Real time

  Every write is announced in gervaz's realtime shape: `automation:connection:created|updated|
  destroyed` and `automation:connection:<site_id>:created|updated|destroyed`, so the Settings
  part's table follows a new connection and a health that changed without a reload.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub, MishkaAutomation.Resources.Notifiers.MemoryNotices],
    extensions: [AshOban, GuardedStruct.AshResource],
    fragments: [MishkaAutomation.Resources.Fragments.ConnectionAdmin]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.{Changes, Validations}
  alias MishkaAutomation.Resources.Checks.InRun
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @writers
  @access [:who, :project_ids, :unattended, :calls_per_minute, :test_after_save, :warn_days]
  @edited [:name, :description, :kind, :options, :base_url | @access]
  @try_every Application.compile_env(
               :mishka_automation,
               [MishkaAutomation.Connection.Skips, :try_every_minutes],
               15
             )

  postgres do
    table "mishka_automation_connections"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :remind_to, on_delete: :nilify
      reference :owner, on_delete: :nilify
      reference :trusted_by, on_delete: :nilify
    end

    custom_indexes do
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true
      index [:trusted_by_id], where: "trusted_by_id IS NOT NULL", all_tenants?: true
      index [:remind_to_id], where: "remind_to_id IS NOT NULL", all_tenants?: true
      index [:remind_at], where: "remind_at IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :try_again do
        action :try_again
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                not is_nil(skipping_since) and is_nil(paused_at) and
                  (is_nil(tried_at) or tried_at <= ago(^@try_every, :minute))
              )

        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(1)
        worker_module_name(MishkaAutomation.Engine.Workers.TryConnection)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.TryConnection)
      end

      trigger :remind do
        action :remind
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not is_nil(remind_at) and remind_at <= now())
        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.RemindConnection)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.RemindConnection)
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :description, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=120])"

    dynamic_field :options,
      doc:
        "What its kind keeps beside the secret, checked by its `MishkaAutomation.ConnectionKind`; never a secret."

    field :base_url, :string, derives: "sanitize(trim) validate(optional=[string, max_len=2048])"
  end

  actions do
    read :read do
      description "The connections of one site, newest first."
      primary? true
      pagination keyset?: true, required?: false, countable: true
    end

    read :master_read do
      description "The connections of every site, newest first: a master on All sites."
      multitenancy :bypass
      pagination keyset?: true, required?: false, countable: true
      validate {TenantContext, require_master: true}
    end

    read :master_get do
      description "One connection of any site by id: a master's Open."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    read :by_slug do
      description "One connection of the site by its slug: its page's address."
      get_by [:slug]
    end

    read :master_by_slug do
      description "The connections of any site with this slug, of the site `site_id` when given: a master's page."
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
      description "Saves a new connection of the person's own site, its secret sealed."
      primary? true
      accept [:name, :description, :kind, :options, :base_url] ++ @access
      allow_post_action_authorization? true

      argument :secret, :string do
        sensitive? true

        description "The key, token, client secret, signing secret or password, before it is sealed."
      end

      argument :ends_in, :string do
        default "never"
        description ~s(When it ends: "never", or "30", "90", "365" days from now.)
      end

      argument :check, :boolean do
        default false

        description "Test it before it is saved: a refused or failed check saves nothing and says why."
      end

      validate {TenantContext, require_master: false}
      validate Validations.ConnectionUsers
      change relate_actor(:owner, allow_nil?: true)
      change Changes.ConnectionSetup
      change {MishkaSlug.Change, from: :name, into: :slug, unique_suffix: true}
      change {Changes.TestConnection, on_save: true}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    create :master_create do
      description "Saves a new connection of the site a master picks, its secret sealed."
      accept [:name, :description, :kind, :options, :base_url, :site_id] ++ @access
      allow_post_action_authorization? true

      argument :secret, :string do
        sensitive? true

        description "The key, token, client secret, signing secret or password, before it is sealed."
      end

      argument :ends_in, :string do
        default "never"
        description ~s(When it ends: "never", or "30", "90", "365" days from now.)
      end

      argument :check, :boolean do
        default false

        description "Test it before it is saved: a refused or failed check saves nothing and says why."
      end

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate Validations.ConnectionUsers
      change relate_actor(:owner, allow_nil?: true)
      change Changes.ConnectionSetup
      change {MishkaSlug.Change, from: :name, into: :slug, unique_suffix: true}
      change {Changes.TestConnection, on_save: true}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    update :update do
      description "Changes a connection of the person's own site; a new secret replaces the saved one, none keeps it."
      primary? true
      require_atomic? false
      accept [:name, :description, :kind, :options, :base_url] ++ @access

      argument :secret, :string do
        sensitive? true
        description "A new secret, or nothing to keep the saved one."
      end

      argument :ends_in, :string do
        default "keep"
        description ~s(When it ends: "keep", "never", or "30", "90", "365" days from now.)
      end

      argument :paused, :boolean do
        description "Switched off: no step can use it until it is switched on again."
      end

      argument :reason, :string do
        constraints max_length: 500
        description "Why, kept in its history (`MishkaAutomation.ConnectionChange`)."
      end

      argument :check, :boolean do
        default false

        description "Test a new secret once it is sealed: the result is kept, the secret stays."
      end

      validate {TenantContext, require_master: false}
      validate Validations.ConnectionUsers
      change Changes.ConnectionSetup
      change Changes.ConnectionWarn
      change {Changes.TestConnection, on_replace: true}
      change {Changes.ConnectionSkips, on: :write}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
      change {Changes.StillAsOpened, fields: @edited, keys: [secret: :sealed_secret]}
    end

    update :master_update do
      description "Changes a connection of any site: a master. A new secret replaces the saved one, none keeps it."
      require_atomic? false
      accept [:name, :description, :kind, :options, :base_url] ++ @access
      multitenancy :bypass

      argument :secret, :string do
        sensitive? true
        description "A new secret, or nothing to keep the saved one."
      end

      argument :ends_in, :string do
        default "keep"
        description ~s(When it ends: "keep", "never", or "30", "90", "365" days from now.)
      end

      argument :paused, :boolean do
        description "Switched off: no step can use it until it is switched on again."
      end

      argument :reason, :string do
        constraints max_length: 500
        description "Why, kept in its history (`MishkaAutomation.ConnectionChange`)."
      end

      argument :check, :boolean do
        default false

        description "Test a new secret once it is sealed: the result is kept, the secret stays."
      end

      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate Validations.ConnectionUsers
      change Changes.ConnectionSetup
      change Changes.ConnectionWarn
      change {Changes.TestConnection, on_replace: true}
      change {Changes.ConnectionSkips, on: :write}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
      change {Changes.StillAsOpened, fields: @edited, keys: [secret: :sealed_secret]}
    end

    destroy :destroy do
      description "Removes a connection of the person's own site. A step that names it fails with a plain sentence."
      primary? true
      require_atomic? false

      argument :reason, :string do
        constraints max_length: 500
        description "Why, kept in its history (`MishkaAutomation.ConnectionChange`)."
      end

      validate {TenantContext, require_master: false}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    destroy :master_destroy do
      description "Removes a connection of any site: a master. A step that names it fails with a plain sentence."
      require_atomic? false
      multitenancy :bypass

      argument :reason, :string do
        constraints max_length: 500
        description "Why, kept in its history (`MishkaAutomation.ConnectionChange`)."
      end

      validate {TenantContext, require_master: true}
      change TenantFromSite
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    read :sendable do
      description "The connections a step may send, by name: of a kind that is sent."

      prepare fn query, _context ->
        query
        |> Ash.Query.filter(kind in ^MishkaAutomation.ConnectionKind.sent_keys())
        |> Ash.Query.sort(name: :asc)
        |> Ash.Query.select([:name])
      end
    end

    read :pick do
      description "The connections a form may name, a page at a time (`MishkaAutomationWeb.Coding.TaskChoices.connections/2` scopes it to one site)."
      multitenancy :bypass
      pagination offset?: true, required?: false
      prepare build(sort: [name: :asc, id: :asc], select: [:name])
    end

    update :trust do
      description "Counts the words a connection brings as the site's own: a person who may change Automation's settings."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate Validations.MayTrust
      change {Changes.Trust, turn: :on}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    update :master_trust do
      description "Counts the words a connection brings as the site's own, on any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate Validations.MayTrust
      change {Changes.Trust, turn: :on}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    update :untrust do
      description "Takes the site's trust in a connection back: a person who may change Automation's settings."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {Changes.Trust, turn: :off}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    update :master_untrust do
      description "Takes the site's trust in a connection back, on any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {Changes.Trust, turn: :off}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    update :test do
      description "Tests a connection of the person's own site: one signed GET to its address, or its secret opened; the result is kept."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change Changes.TestConnection
      change {Changes.ConnectionSkips, on: :test}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    update :master_test do
      description "Tests a connection of any site: a master. One signed GET to its address, or its secret opened; the result is kept."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.TestConnection
      change {Changes.ConnectionSkips, on: :test}
      emit MishkaAutomation.Engine.Signals, :connection_changed, dynamic?: true
      change Changes.ConnectionHistory
    end

    action :sign, :map do
      description "A running step's request, signed with the connection of its run's site named `name`."

      argument :run_id, :uuid, allow_nil?: false
      argument :name, :string, allow_nil?: false
      argument :url, :string

      run MishkaAutomation.Resources.Actions.Sign
    end

    read :engine_read do
      description "The reminder's read: every site's connections when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    update :remind_me do
      description "Reminds the person in the bell before its secret ends: in 3 days, or the day before it ends."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change Changes.ConnectionRemind
    end

    update :master_remind_me do
      description "Reminds the master in the bell before the secret of a connection of any site ends."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.ConnectionRemind
    end

    update :forget_reminder do
      description "Takes the reminder back: no note is sent."
      accept []
      validate {TenantContext, require_master: false}
      change set_attribute(:remind_at, nil)
      change set_attribute(:remind_to_id, nil)
    end

    update :master_forget_reminder do
      description "Takes the reminder of a connection of any site back: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:remind_at, nil)
      change set_attribute(:remind_to_id, nil)
    end

    update :remind do
      description "Its reminder came: the person who asked is told in the bell, and the reminder is cleared."
      require_atomic? false
      change Changes.ConnectionRemind
    end

    update :try_again do
      description "The engine tests a connection that skips runs, as \"Test it\" does: taken, the runs start again."
      require_atomic? false
      accept []
      change {Changes.TestConnection, trial: true}
      change set_attribute(:tried_at, &DateTime.utc_now/0)
      change {Changes.ConnectionSkips, on: :test}
    end

    update :skipping do
      description "The engine: a workflow began to skip its runs while this connection is refused."
      accept []
      change set_attribute(:skipping_since, &DateTime.utc_now/0)
    end

    update :working do
      description "The engine: it works again, so no workflow skips its runs for it."
      accept []
      change set_attribute(:skipping_since, nil)
      change set_attribute(:tried_at, nil)
    end

    update :used do
      description "The engine writes the last use, and whether the other side refused it (nil: the answer says nothing about it, so that stays as it was)."
      require_atomic? false

      argument :refused, :boolean, default: false

      argument :at, :utc_datetime_usec do
        description "When it was used: now when not given; a memory run's uses are written later."
      end

      change fn changeset, _context ->
        at = Ash.Changeset.get_argument(changeset, :at) || DateTime.utc_now()
        changeset = Ash.Changeset.change_attribute(changeset, :last_used_at, at)

        case Ash.Changeset.get_argument(changeset, :refused) do
          true ->
            Ash.Changeset.change_attribute(changeset, :refused_at, at)

          false ->
            Ash.Changeset.change_attributes(changeset, %{
              refused_at: nil,
              taken_at: at,
              failed_at: nil,
              failed_why: nil
            })

          nil ->
            changeset
        end
      end
    end
  end

  policies do
    bypass [action([:engine_read, :remind, :try_again]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:engine_read, :remind, :try_again, :skipping, :working]) do
      forbid_if always()
    end

    policy action([:used, :sign]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action([:trust, :master_trust, :untrust, :master_untrust]) do
      forbid_if InRun
      authorize_if always()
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
    prefix "automation:connection"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
  end

  changes do
    change Changes.CountConnections, on: [:create, :destroy]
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
      description "What steps pick it by, unique in the site whatever its case."
    end

    attribute :slug, :string do
      allow_nil? false
      public? true
      constraints max_length: 60
      description "Its address, made from its name when it is saved and kept on a rename."
    end

    attribute :description, :string do
      public? true
      constraints max_length: 120, trim?: true
    end

    attribute :kind, :string do
      allow_nil? false
      public? true
      description "The key of its `MishkaAutomation.ConnectionKind`."
    end

    attribute :options, :map do
      allow_nil? false
      public? true
      default %{}
      description "What its kind keeps beside the secret, never a secret."
    end

    attribute :base_url, :string do
      public? true
      constraints max_length: 2048, trim?: true
      description "Where it may be sent; nil for a kind that is never sent."
    end

    attribute :sealed_secret, :string do
      allow_nil? false
      sensitive? true
      description "The secret, sealed (`MishkaAutomation.Connections`)."
    end

    attribute :ends_at, :utc_datetime_usec, public?: true
    attribute :paused_at, :utc_datetime_usec, public?: true
    attribute :last_used_at, :utc_datetime_usec, public?: true

    attribute :refused_at, :utc_datetime_usec do
      public? true
      description "When the other side last refused it (401 or 403); nil once it is taken again."
    end

    attribute :taken_at, :utc_datetime_usec do
      public? true

      description "When the other side last took its secret, in a test or a step's call; nil: not yet."
    end

    attribute :failed_at, :utc_datetime_usec do
      public? true
      description "When its last test failed without a word on the secret; nil once it is taken."
    end

    attribute :failed_why, :string do
      public? true
      constraints max_length: 500
      description "Why its last test failed, as a person reads it."
    end

    attribute :skipping_since, :utc_datetime_usec do
      public? true

      description "Since when a workflow skips its runs because the other side refuses it; nil: none does."
    end

    attribute :tried_at, :utc_datetime_usec do
      public? true

      description "When the engine last tried it while workflows skip their runs (every 15 minutes)."
    end

    attribute :remind_at, :utc_datetime_usec do
      public? true

      description "When the person who asked (`remind_to`) is reminded that its secret ends; nil: no reminder."
    end

    attribute :trusted_at, :utc_datetime_usec do
      public? true

      description "Since when the site trusts it: words through it count as the site's own (`MishkaAutomation.Guard.Trusted`); nil: it does not."
    end

    attribute :who, :atom do
      allow_nil? false
      public? true
      default :site
      constraints one_of: [:site, :projects, :owner]

      description "Who may use it: everyone on the site, the workflows of `project_ids`, or only the workflows of the person who added it (`owner`)."
    end

    attribute :project_ids, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      description "The projects whose workflows may use it, when `who` is `:projects`."
    end

    attribute :unattended, :boolean do
      allow_nil? false
      public? true
      default true
      description "Runs that start by themselves (a schedule, a webhook, an event) may use it."
    end

    attribute :calls_per_minute, :integer do
      public? true
      constraints min: 1, max: 100_000
      description "The most calls its steps make in a minute; nil: no limit."
    end

    attribute :test_after_save, :boolean do
      allow_nil? false
      public? true
      default false
      description "Test it once each time it is saved."
    end

    attribute :warn_days, :integer do
      public? true
      constraints min: 1, max: 90

      description "Tell the person who added it this many days before it ends; nil: the 7 days its health says."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      public? true
    end

    belongs_to :owner, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who added it: the person \"Only me\" names, and who is warned before it ends."
    end

    belongs_to :trusted_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who trusts it (`trusted_at`)."
    end

    belongs_to :remind_to, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who is reminded that its secret ends (`remind_at`)."
    end

    has_many :calls, MishkaAutomation.ConnectionCall do
      public? true
      description "Its uses, by a step of a run or by a test (`MishkaAutomation.ConnectionCall`)."
    end

    has_many :model_keys, MishkaAutomation.ModelProviderKey do
      public? true
      description "The model providers it is a key of (`MishkaAutomation.ModelProviderKey`)."
    end
  end

  calculations do
    calculate :health,
              :atom,
              expr(
                cond do
                  not is_nil(paused_at) -> :paused
                  not is_nil(ends_at) and ends_at <= now() -> :ended
                  not is_nil(refused_at) -> :refused
                  not is_nil(failed_at) -> :failed
                  not is_nil(ends_at) and ends_at <= datetime_add(now(), 7, :day) -> :ends_soon
                  is_nil(taken_at) -> :untested
                  true -> :ok
                end
              ) do
      public? true
      constraints one_of: [:ok, :untested, :ends_soon, :failed, :refused, :ended, :paused]
    end

    calculate :used_by, :integer, MishkaAutomation.Resources.Calculations.UsedBy do
      public? true
      description "The workflows of its site whose steps name it, archived ones left out."
    end
  end

  aggregates do
    # A key links a connection of the same site (`Validations.OnSite`), so the rows read across
    # sites are this site's: the master's All sites table reads it with no tenant.
    first :model_provider, [:model_keys, :provider], :slug do
      public? true
      multitenancy :bypass
      description "The slug of the first model provider it is a key of; nil: none."
    end

    exists :for_channel, MishkaAutomation.Channel do
      public? true
      multitenancy :bypass
      filter expr(connection == parent(name) and site_id == parent(site_id))
      description "Whether a channel the site made itself sends with it."
    end
  end

  identities do
    identity :name_in_site, [:name] do
      message "A connection with this name exists."
    end

    identity :slug_in_site, [:slug]
  end
end
