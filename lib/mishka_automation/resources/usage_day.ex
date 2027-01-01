# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.UsageDay do
  @moduledoc """
  The spend of one site on one day, one line for each workflow, project, person, team, provider,
  model and kind of call (#257), so a page and a budget never sum the raw usage rows: the lines
  of a month are at most a few thousand, whatever the month holds. Its numbers are the sums of its
  usage rows (`MishkaAutomation.Usage`): the calls, the tokens of each kind, the cost in US
  dollars and the calls no full price is known for (`unpriced_calls`), so a sum of lines never reads
  as free when its model has no price.

  Kept by the write of the usage row itself: a first write emits `:spent`
  (`MishkaAutomation.Spend.Signals`) and `:add` adds it to its line in the same transaction, in
  one upsert (an atomic increment of each number), so a line always equals the sum of its rows
  and two calls of one line at once both count. A line's empty ids are one line (the identity's
  nils are not distinct), so the calls with no workflow or no person of a day share one line.

  Read by whoever reads usage (`MishkaAutomation.Usage.readers/0`), on their own site, and by a
  master on every site at once (`:every_site`); the budgets read it as the system
  (`MishkaAutomation.Spend.spent/3`), the pages through `MishkaAutomation.Spend.Page`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @counted [
    :tokens_in,
    :tokens_out,
    :cache_read,
    :cache_write,
    :reasoning,
    :cost,
    :unpriced_calls
  ]

  postgres do
    table "mishka_automation_usage_days"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :model_provider, ignore?: true
    end
  end

  actions do
    read :read do
      description "What the person's own site spent each day, for each workflow, project, person, team, model and kind of call."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :every_site do
      description "Every site's day lines at once, for what a master on All sites counts (the Overview, the Control room)."
      multitenancy :bypass
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
    end

    create :add do
      description "Adds one usage row to its day's line: the usage's own, through `:spent`."

      accept [
        :day,
        :kind,
        :workflow_id,
        :project_id,
        :person_id,
        :team_id,
        :provider,
        :provider_id,
        :model | @counted
      ]

      upsert? true
      upsert_identity :one_line
      upsert_fields [:calls | @counted]
      change set_attribute(:calls, 1)
      change atomic_update(:calls, expr(calls + 1))
      change atomic_update(:tokens_in, expr(tokens_in + upsert_conflict(:tokens_in)))
      change atomic_update(:tokens_out, expr(tokens_out + upsert_conflict(:tokens_out)))
      change atomic_update(:cache_read, expr(cache_read + upsert_conflict(:cache_read)))
      change atomic_update(:cache_write, expr(cache_write + upsert_conflict(:cache_write)))
      change atomic_update(:reasoning, expr(reasoning + upsert_conflict(:reasoning)))
      change atomic_update(:cost, expr(cost + upsert_conflict(:cost)))

      change atomic_update(
               :unpriced_calls,
               expr(unpriced_calls + upsert_conflict(:unpriced_calls))
             )

      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
    end
  end

  policies do
    bypass [action(:add), signal_in(MishkaAutomation.Spend.Signals, :spent)] do
      authorize_if always()
    end

    policy action(:add) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: MishkaAutomation.Usage.readers()}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :day, :date, allow_nil?: false, public?: true

    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:model, :knowledge, :tool, :agent, :eval]]

    attribute :workflow_id, :uuid, public?: true
    attribute :project_id, :uuid, public?: true
    attribute :person_id, :uuid, public?: true
    attribute :team_id, :uuid, public?: true
    attribute :provider, :string, public?: true, constraints: [max_length: 120]
    attribute :provider_id, :uuid, public?: true
    attribute :model, :string, public?: true, constraints: [max_length: 200]
    attribute :calls, :integer, allow_nil?: false, default: 0, public?: true
    attribute :tokens_in, :integer, allow_nil?: false, default: 0, public?: true
    attribute :tokens_out, :integer, allow_nil?: false, default: 0, public?: true
    attribute :cache_read, :integer, allow_nil?: false, default: 0, public?: true
    attribute :cache_write, :integer, allow_nil?: false, default: 0, public?: true
    attribute :reasoning, :integer, allow_nil?: false, default: 0, public?: true
    attribute :cost, :decimal, allow_nil?: false, default: Decimal.new(0), public?: true

    attribute :unpriced_calls, :integer do
      allow_nil? false
      default 0
      public? true

      description "Its calls the price list prices only in part, or not at all: `cost` is then the least they cost."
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

    belongs_to :model_provider, MishkaAutomation.ModelProvider do
      source_attribute :provider_id
      define_attribute? false

      description "The provider it was paid to, none once it is removed: no foreign key, so the spend stays."
    end
  end

  signals_in do
    from MishkaAutomation.Spend.Signals do
      on :spent, :add
    end
  end

  identities do
    identity :one_line,
             [
               :day,
               :kind,
               :workflow_id,
               :project_id,
               :person_id,
               :team_id,
               :provider,
               :provider_id,
               :model
             ],
             nils_distinct?: false
  end
end
