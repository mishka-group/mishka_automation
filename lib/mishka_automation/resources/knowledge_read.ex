# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeRead do
  @moduledoc """
  What one step of a run read through search, or was not allowed to (`outcome`: `:read`,
  `:not_allowed`, the latter from a linked source's own check, #239): the note and the version it
  read, or the item, with the place of the piece and a copy of the title and the scope, so the
  run's record still shows what it read after the note goes old or is archived.

  Written by search for a reader of a run (`MishkaAutomation.Knowledge.Reader.for_run/3`), one
  row per hit, in one insert. Read by the person the run read as, and by a master and a holder of
  all of Automation unless the note was personal.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Knowledge.NoteScope
  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master, OwnRow}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @readers [
    "admin:dashboard:automation:knowledge",
    "admin:api:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory",
    "admin:dashboard:automation:knowledge:share",
    "admin:api:automation:knowledge:share"
  ]

  postgres do
    table "mishka_automation_knowledge_reads"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :search, on_delete: :nilify
      reference :item, on_delete: :nilify
      reference :note, on_delete: :nilify
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:run_id, :inserted_at]
      index [:run_id], all_tenants?: true
      index [:note_id], where: "note_id IS NOT NULL", all_tenants?: true
      index [:search_id], where: "search_id IS NOT NULL", all_tenants?: true
      index [:item_id], where: "item_id IS NOT NULL", all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The reads of the person's own site they may see."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "The reads of every site a master may see."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_run do
      description "What one run read through search, or was not allowed to, in order."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id))
      prepare build(sort: [inserted_at: :asc, id: :asc])
      pagination offset?: true, countable: true, default_limit: 50, required?: false
    end

    create :keep do
      description "Keeps what a step read: search's own, in one insert a search."

      accept [
        :run_id,
        :step_id,
        :search_id,
        :item_id,
        :note_id,
        :version_number,
        :title,
        :scope,
        :place,
        :rank,
        :outcome,
        :by_id
      ]

      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
    end
  end

  policies do
    policy action(:keep) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if {OwnRow, by: [:by_id]}
      authorize_if {KnowledgeReach, of: :log}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :step_id, :string, public?: true, constraints: [max_length: 120]
    attribute :version_number, :integer, public?: true
    attribute :title, :string, public?: true, constraints: [max_length: 300]

    attribute :scope, :atom do
      allow_nil? false
      public? true
      default :site
      constraints one_of: NoteScope.scopes()
    end

    attribute :place, :integer, public?: true

    attribute :rank, :integer do
      public? true
      constraints min: 1

      description "Where the note came among the search's hits, 1 the first: the Note page's \"usual place\"."
    end

    attribute :outcome, :atom do
      allow_nil? false
      public? true
      default :read
      constraints one_of: [:read, :not_allowed]
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :run, MishkaAutomation.Run, allow_nil?: false, public?: true
    belongs_to :search, MishkaAutomation.KnowledgeSearch, public?: true
    belongs_to :item, MishkaAutomation.KnowledgeItem, public?: true
    belongs_to :note, MishkaAutomation.KnowledgeNote, public?: true

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end
end
