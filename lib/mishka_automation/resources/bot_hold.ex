# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BotHold do
  @moduledoc """
  A person's hold on a team of bots (#58): while one is open, no bot of the team starts anything, and what
  reaches the team waits in its mailbox.

  Several people may hold a team at once, each with a hold of their own, and it works again when the last
  one is lifted. Whoever put a hold on lifts it as they like. Lifting another person's asks why
  (`MishkaAutomation.Resources.Validations.BotHoldReason`), and the row keeps who did and the reason. A
  budget that is spent holds a team too, with no row here: `MishkaAutomation.Budget` says it.

  The workflow of each of its bots is paused with the first hold and goes on with the last
  (`MishkaAutomation.Bots.Body.stand/2`), so the engine itself starts nothing.

  Each write is told on the site's bots topic (`MishkaAutomation.Topics.bots/1`) as `hold`. A hold goes with
  its team.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.BotTeamStands
  alias MishkaAutomation.Resources.Validations.{BotHoldReason, OnSite}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]
  @readers ["admin:dashboard:automation:bots", "admin:api:automation:bots"] ++ @writers
  @lifted dgettext_noop("errors", "This hold is lifted already.")

  postgres do
    table "mishka_automation_bot_holds"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    identity_wheres_to_sql one_each: "lifted_at IS NULL"

    references do
      reference :site, on_delete: :delete
      reference :team, on_delete: :delete
      reference :by, on_delete: :nilify
      reference :lifted_by, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:team_id, :id], all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:lifted_by_id], where: "lifted_by_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The holds on the teams of the person's own site, the lifted ones too."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :read_any do
      description "Reads the holds of any site for the page of their team, whichever site the reader stands on."
      multitenancy :bypass
    end

    read :master_get do
      description "Reads one hold of any site by id: a master."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    read :master_list do
      description "The holds on the teams of every site: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :hold do
      description "Holds a team: it starts nothing until every hold is lifted. A run that is going finishes."
      primary? true
      accept [:team_id, :note]
      validate {TenantContext, require_master: false}
      change relate_actor(:by)
      change BotTeamStands
    end

    create :master_hold do
      description "Holds a team of the site a master names."
      accept [:site_id, :team_id, :note]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change relate_actor(:by)
      change BotTeamStands
    end

    update :lift do
      description "Lifts a hold: one's own as one likes, another person's with a reason."
      primary? true
      require_atomic? false
      accept [:lift_note]
      validate {TenantContext, require_master: false}
      validate attribute_equals(:lifted_at, nil), message: @lifted
      validate BotHoldReason
      change filter(expr(is_nil(lifted_at)))
      change set_attribute(:lifted_at, &DateTime.utc_now/0)
      change relate_actor(:lifted_by)
      change BotTeamStands
    end

    update :master_lift do
      description "Lifts a hold on a team of any site: a master."
      require_atomic? false
      accept [:lift_note]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:lifted_at, nil), message: @lifted
      validate BotHoldReason
      change filter(expr(is_nil(lifted_at)))
      change set_attribute(:lifted_at, &DateTime.utc_now/0)
      change relate_actor(:lifted_by)
      change BotTeamStands
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type([:create, :update]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action_type([:read, :update]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [[nil, :site_id], "bots"], event: "hold"
    publish_all :update, [[nil, :site_id], "bots"], event: "hold"
  end

  validations do
    validate {OnSite,
              field: :team_id,
              resource: MishkaAutomation.BotTeam,
              where: [archived_at: nil],
              message: gettext_noop("This team is not here.")},
             on: [:create]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :note, :string do
      public? true
      constraints max_length: 200
      description "Why the team is held, for the others."
    end

    attribute :lifted_at, :utc_datetime_usec, public?: true

    attribute :lift_note, :string do
      public? true
      constraints max_length: 200
      description "Why somebody else lifted it."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :team, MishkaAutomation.BotTeam do
      allow_nil? false
      public? true
      read_action :read_any
    end

    belongs_to :by, User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who holds the team."
    end

    belongs_to :lifted_by, User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end
  end

  calculations do
    calculate :by_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :by_id} do
      public? true
      description "Who holds it, as the reader may read them."
    end

    calculate :lifted_by_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :lifted_by_id} do
      public? true
      description "Who lifted it, as the reader may read them."
    end
  end

  identities do
    identity :one_each, [:team_id, :by_id],
      where: expr(is_nil(lifted_at)),
      message: "holds this team already"
  end
end
