# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeNoteDay do
  @moduledoc """
  How many searches found one note on one day (`finds`), for the note page's chart (#234). Every
  search adds one to each note among its hits, in one bulk upsert (`:count`, an atomic increment
  on the note and the day). Read by whoever reads the note.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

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
    table "mishka_automation_knowledge_note_days"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :note, on_delete: :delete
    end

    custom_indexes do
      index [:note_id], all_tenants?: true
    end
  end

  actions do
    read :engine_read do
      description "The system's read behind notes of several sites a person already read: how often each was found."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :read do
      description "The finds per day of the notes of the person's own site they may read."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_note do
      description "One note's finds per day, the last day first."
      argument :note_id, :uuid, allow_nil?: false
      filter expr(note_id == ^arg(:note_id))
      prepare build(sort: [day: :desc])
      pagination offset?: true, countable: true, default_limit: 90, required?: false
    end

    create :count do
      description "Adds one find to a note's day: search's own, one bulk upsert a search."
      accept [:note_id, :day]
      upsert? true
      upsert_identity :one_day
      upsert_fields [:finds]
      change set_attribute(:finds, 1)
      change atomic_update(:finds, expr(finds + 1))
      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
    end
  end

  policies do
    policy action([:engine_read, :count]) do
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
      authorize_if {KnowledgeReach, of: :version}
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
    attribute :finds, :integer, allow_nil?: false, public?: true, default: 0
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :note, MishkaAutomation.KnowledgeNote, allow_nil?: false, public?: true
  end

  identities do
    identity :one_day, [:note_id, :day]
  end
end
