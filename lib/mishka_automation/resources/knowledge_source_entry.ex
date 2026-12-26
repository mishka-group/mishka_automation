# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeSourceEntry do
  @moduledoc """
  What a `MishkaAutomation.KnowledgeSource` remembers of one thing it found (#238): a page's
  address, a feed entry's id or a file's id (`key`, one per source), the hash of its text when it
  was last kept, and what became of it (`state`):

    * `:kept`: captured (`capture_id`), or kept again as a new version of its note when it changed;
    * `:waiting`: found over the day's cap, kept on a later day;
    * `:gone`: a complete run no longer found it on its site; its note stays.

  Only the source's run writes them (`MishkaAutomation.Knowledge.Sources`); a person reads them
  through the source (`:read`, the same site).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.KnowledgeReach
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @readers [
    "admin:dashboard:automation:knowledge",
    "admin:api:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory"
  ]

  postgres do
    table "mishka_automation_knowledge_source_entries"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :source, on_delete: :delete
      reference :capture, on_delete: :nilify
      reference :note, on_delete: :nilify
    end

    custom_indexes do
      index [:source_id, :kept_at], all_tenants?: true
      index [:capture_id], where: "capture_id IS NOT NULL", all_tenants?: true
      index [:note_id], where: "note_id IS NOT NULL", all_tenants?: true
      index [:site_id, :writer], where: "writer IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :keep do
      description "Keeps what a run found of one thing, or what changed of it: the run's own, many at once."
      upsert? true
      upsert_identity :one_key
      upsert_fields [:title, :hash, :state, :capture_id, :note_id, :kept_at, :seen_at]

      accept [
        :source_id,
        :key,
        :title,
        :hash,
        :state,
        :capture_id,
        :note_id,
        :kept_at,
        :seen_at,
        :writer
      ]
    end

    update :gone do
      description "Marks what a complete run no longer found: the run's own."
      accept []
      change set_attribute(:state, :gone)
    end

    destroy :forget do
      description "Whoever wrote it in a chat asked to be forgotten (`MishkaAutomation.Bots.Forget`)."
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if MishkaAutomation.Resources.Checks.Master
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if {KnowledgeReach, of: :entry}
    end

    policy action([:keep, :gone, :forget]) do
      forbid_if always()
    end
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
      constraints min_length: 1, max_length: 2000
    end

    attribute :title, :string, public?: true, constraints: [max_length: 200]
    attribute :hash, :string, public?: true, constraints: [max_length: 200]

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :kept
      constraints one_of: [:kept, :waiting, :gone]
    end

    # Whose words of a chat it holds, as a hash (`MishkaAutomation.Knowledge.Source.ChatRoom.writer/2`), so that they
    # can be forgotten.
    attribute :writer, :string, constraints: [max_length: 64]

    attribute :kept_at, :utc_datetime_usec, public?: true
    attribute :seen_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :source, MishkaAutomation.KnowledgeSource, allow_nil?: false, public?: true
    belongs_to :capture, MishkaAutomation.KnowledgeCapture, public?: true
    belongs_to :note, MishkaAutomation.KnowledgeNote, public?: true
  end

  identities do
    identity :one_key, [:source_id, :key]
  end
end
