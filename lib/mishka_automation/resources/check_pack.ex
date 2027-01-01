# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CheckPack do
  @moduledoc """
  What a site keeps about a pack of checks (#337): a pack a person made here, with its name and its
  checks, or what the site changed on a pack a plugin brings: the checks it added and whether it
  switched it off, with why. A plugin's pack nobody changed has no row. `MishkaAutomation.Evals.Packs`
  reads both together, and a step names a pack by its `key`.

  A check a person adds names a check that is installed and its options, never a command
  (`MishkaAutomation.Resources.Changes.AddPackCheck`). Changes to `checks` lock the row, so two
  people who add at the same time both keep theirs.

  A check of the pack, a plugin's too, can be on from a later profile here, or only write down what it
  found (`set_check`, kept in `overrides` with why and who). A pack follows the rule of its checks: to make one of
  security weaker, take it out, or switch its pack off takes a second person (`ask_…`,
  `MishkaAutomation.Evals.PackRule`).

  Who may open workflows, or Checks and learning, reads the packs; a site admin of Automation changes the site's own, a
  master any site's (`master_…`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [GuardedStruct.AshResource]

  alias MishkaAutomation.Evals.PackRule
  alias MishkaAutomation.Resources.Changes.{AddPackCheck, OffPack, PackAgreed, SetPackCheck}
  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaAutomation.Resources.Validations.{ConnectionUsers, MadePack, UnusedPack}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @read [
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow",
    "admin:dashboard:automation:checks"
  ]
  @write ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @said [:name, :note, :profile, :project_ids]

  postgres do
    table "mishka_automation_check_packs"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string, derives: "sanitize(trim, squish) validate(string, max_len=40)"
    field :note, :string, derives: "sanitize(trim, squish) validate(string, max_len=160)"
  end

  actions do
    read :read do
      description "What the site changed on its packs of checks: the packs made here, the checks added to a plugin's pack and the packs switched off. `mishka_automation` says every pack of a site with its checks in `Evals.Packs`."
      primary? true

      pagination keyset?: true,
                 offset?: true,
                 default_limit: 50,
                 max_page_size: 200,
                 required?: false
    end

    read :master_read do
      description "What every site changed on its packs of checks: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      pagination keyset?: true, offset?: true, required?: false
    end

    create :make do
      description "Makes a pack of checks of the site, empty: its checks are added with `add_check`."
      accept @said
      validate {TenantContext, require_master: false}
      validate present(:name)
      validate {ConnectionUsers, who: false}
      change set_attribute(:key, &MishkaAutomation.Evals.Packs.made_key/0)
      change relate_actor(:by, allow_nil?: true)
    end

    create :master_make do
      description "Makes a pack of checks of the site a master picks, empty."
      accept [:site_id | @said]
      validate {TenantContext, require_master: true}
      validate present([:site_id, :name])
      validate {ConnectionUsers, who: false}
      change TenantFromSite
      change set_attribute(:key, &MishkaAutomation.Evals.Packs.made_key/0)
      change relate_actor(:by, allow_nil?: true)
    end

    create :own do
      description "The site's row of a pack a plugin brings, made when there is none, so the site can add a check to it or switch it off."
      accept [:key]
      upsert? true
      upsert_identity :one_per_key
      upsert_fields [:key]
      validate {TenantContext, require_master: false}
      validate {MadePack, made: false}
    end

    create :master_own do
      description "A site's row of a pack a plugin brings, made when there is none: a master."
      accept [:site_id, :key]
      upsert? true
      upsert_identity :one_per_key
      upsert_fields [:key]
      validate {TenantContext, require_master: true}
      validate present(:site_id)
      validate {MadePack, made: false}
      change TenantFromSite
    end

    update :change do
      description "Changes the name, the note, the profile or the projects of a pack made on the site."
      primary? true
      require_atomic? false
      accept @said
      validate {TenantContext, require_master: false}
      validate {MadePack, made: true}
      validate present(:name)
      validate {ConnectionUsers, who: false}
    end

    update :master_change do
      description "Changes the name, the note, the profile or the projects of a pack of any site: a master."
      require_atomic? false
      multitenancy :bypass
      accept @said
      validate {TenantContext, require_master: true}
      validate {MadePack, made: true}
      validate present(:name)
      validate {ConnectionUsers, who: false}
    end

    update :add_check do
      description "Adds a check to the pack: `check` is `%{check: key, name:, options:, from: light|standard|strict, when_fails: hold|ask|note, timeout_seconds:}`, its key one of an installed check that reads a step. No command is taken."
      require_atomic? false
      accept []
      argument :check, :map, allow_nil?: false
      validate {TenantContext, require_master: false}
      change AddPackCheck
    end

    update :master_add_check do
      description "Adds a check to a pack of any site: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :check, :map, allow_nil?: false
      validate {TenantContext, require_master: true}
      change AddPackCheck
    end

    update :remove_check do
      description "Takes a check a person added out of the pack, by its `check_id`. A check a plugin brings stays, and one of security is refused: `ask_remove_check` asks a second person."
      require_atomic? false
      accept []
      argument :check_id, :string, allow_nil?: false
      validate {TenantContext, require_master: false}
      change {AddPackCheck, remove: true}
    end

    update :master_remove_check do
      description "Takes a check a person added out of a pack of any site: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :check_id, :string, allow_nil?: false
      validate {TenantContext, require_master: true}
      change {AddPackCheck, remove: true}
    end

    update :ask_remove_check do
      description "Asks a second person, on a card in Decisions, whether a security check a person added may leave the pack, with why. Whoever asks can't answer it."
      require_atomic? false
      accept []
      argument :check_id, :string, allow_nil?: false
      argument :reason, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: false}
      change {AddPackCheck, remove: true, ask: true}
    end

    update :master_ask_remove_check do
      description "Asks a second person whether a security check may leave a pack of any site: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :check_id, :string, allow_nil?: false
      argument :reason, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: true}
      change {AddPackCheck, remove: true, ask: true}
    end

    update :set_check do
      description "Sets one check of the pack by its `check_id`: `from` which profile it is on (a later one than its pack's, or `own`) and `when_fails` `note` (it only writes down what it finds) or `own`, with the `reason`. A security check is refused when this makes it weaker: `ask_check` asks a second person. With neither it takes back a question that waits."
      require_atomic? false
      accept []
      argument :check_id, :string, allow_nil?: false
      argument :from, :atom, constraints: [one_of: [:own, :light, :standard, :strict]]
      argument :when_fails, :atom, constraints: [one_of: [:own, :note]]
      argument :reason, :string, constraints: [max_length: 200]
      validate {TenantContext, require_master: false}
      change SetPackCheck
    end

    update :master_set_check do
      description "Sets one check of a pack of any site, with why: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :check_id, :string, allow_nil?: false
      argument :from, :atom, constraints: [one_of: [:own, :light, :standard, :strict]]
      argument :when_fails, :atom, constraints: [one_of: [:own, :note]]
      argument :reason, :string, constraints: [max_length: 200]
      validate {TenantContext, require_master: true}
      change SetPackCheck
    end

    update :ask_check do
      description "Asks a second person, on a card in Decisions, whether a security check of the pack may be on from a later profile or only write down what it finds, with why. Whoever asks can't answer it."
      require_atomic? false
      accept []
      argument :check_id, :string, allow_nil?: false
      argument :from, :atom, constraints: [one_of: [:own, :light, :standard, :strict]]
      argument :when_fails, :atom, constraints: [one_of: [:own, :note]]
      argument :reason, :string, constraints: [max_length: 200]
      validate {TenantContext, require_master: false}
      change {SetPackCheck, ask: true}
    end

    update :master_ask_check do
      description "Asks a second person about a security check of a pack of any site: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :check_id, :string, allow_nil?: false
      argument :from, :atom, constraints: [one_of: [:own, :light, :standard, :strict]]
      argument :when_fails, :atom, constraints: [one_of: [:own, :note]]
      argument :reason, :string, constraints: [max_length: 200]
      validate {TenantContext, require_master: true}
      change {SetPackCheck, ask: true}
    end

    update :check_agreed do
      description "The card of an `ask_…` action was answered: a yes does what was asked, a no leaves it as it is."
      require_atomic? false
      accept []
      argument :check_id, :string, allow_nil?: false
      argument :yes, :boolean, allow_nil?: false
      change PackAgreed
    end

    update :switch_off do
      description "Switches the pack off, with why: a step that uses it goes on without its checks, and its log says so. One that holds a security check is refused: `ask_switch_off` asks a second person."
      require_atomic? false
      accept []
      argument :reason, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: false}
      change {OffPack, does: :off}
    end

    update :master_switch_off do
      description "Switches a pack of any site off, with why: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :reason, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: true}
      change {OffPack, does: :off}
    end

    update :ask_switch_off do
      description "Asks a second person, on a card in Decisions, whether a pack that holds a security check may be switched off, with why. Whoever asks can't answer it."
      require_atomic? false
      accept []
      argument :reason, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: false}
      change {OffPack, does: :ask}
    end

    update :master_ask_switch_off do
      description "Asks a second person whether a pack of any site may be switched off: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :reason, :string, allow_nil?: false, constraints: [max_length: 200]
      validate {TenantContext, require_master: true}
      change {OffPack, does: :ask}
    end

    update :switch_on do
      description "Switches the pack on again, or takes back the question whether it may be switched off."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {OffPack, does: :on}
    end

    update :master_switch_on do
      description "Switches a pack of any site on again: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      change {OffPack, does: :on}
    end

    destroy :destroy do
      description "Removes a pack made on the site. One a workflow still uses stays."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate {MadePack, made: true}
      validate UnusedPack
      change after_action(fn _changeset, pack, _context -> {PackRule.all_ended(pack), pack} end)
    end

    destroy :master_destroy do
      description "Removes a pack made on any site: a master. One a workflow still uses stays."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate {MadePack, made: true}
      validate UnusedPack
      change after_action(fn _changeset, pack, _context -> {PackRule.all_ended(pack), pack} end)
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @read}
    end

    policy action(:check_agreed) do
      forbid_if always()
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @write}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:check_pack"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
    publish_all :destroy, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :key, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
      description "The key a step names it by: a plugin's pack's own, or `made.<id>`."
    end

    attribute :name, :string do
      public? true
      constraints max_length: 40
      description "Its name, for a pack made on the site; nil on a plugin's, which has its own."
    end

    attribute :note, :string, public?: true, constraints: [max_length: 160]

    attribute :profile, :atom do
      allow_nil? false
      public? true
      default :standard
      constraints one_of: [:light, :standard, :strict]
      description "The profile a step starts with when it picks the pack."
    end

    attribute :project_ids, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 50
      description "The projects whose workflows may pick it; empty for all of them."
    end

    attribute :checks, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "The checks people added, each with its id, its check's key, its options, from which profile it is on, what happens when it fails and since when it is there."
    end

    attribute :overrides, :map do
      allow_nil? false
      public? true
      default %{}

      description "What the site set on single checks, by their id: `from` and `when_fails` where they are not the pack's own, `reason`, `by` and `at`, and under `asked` what waits for a second person; a question about the whole pack stands under `*`."
    end

    attribute :off_at, :utc_datetime_usec, public?: true
    attribute :off_reason, :string, public?: true, constraints: [max_length: 200]

    timestamps(public?: true)
  end

  relationships do
    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who made it."
    end

    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end
  end

  identities do
    identity :one_per_key, [:key]
  end
end
