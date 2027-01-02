# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeNoteVersion do
  @moduledoc """
  One version of a `MishkaAutomation.KnowledgeNote`'s text: its number (1 for the first), the
  text, its summary, what changed and who wrote it. Written only by the note's own add and edit,
  through its `:versions` relationship (`MishkaAutomation.Resources.Changes.KnowledgeNoteSave`),
  never changed after.

  A version is `old` once a newer one is kept (its number is below the note's
  `version_number`), and stays readable: a run that read it shows what it read. It is read by
  whoever reads its note (`MishkaAutomation.Resources.Checks.KnowledgeReach`), an archived note
  too (its `note` reads through the note's `:of_version`, which keeps archived ones), and goes
  when the note is deleted.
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
    table "mishka_automation_knowledge_note_versions"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :note, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:note_id], all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:cleaning_id], where: "cleaning_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    read :of_note do
      description "Every version of one note, the newest first."
      argument :note_id, :uuid, allow_nil?: false
      filter expr(note_id == ^arg(:note_id))
      prepare build(sort: [number: :desc])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :of_waiting do
      description "Which versions, named by themselves or by their note, are of a note that waits for a person, on any site: asked before an agent is handed their text."
      multitenancy :bypass
      argument :ids, {:array, :uuid}, allow_nil?: false
      argument :note_ids, {:array, :uuid}, allow_nil?: false

      filter expr(
               (id in ^arg(:ids) or note_id in ^arg(:note_ids)) and
                 (note.state == :needs_approval or
                    (note.state in [:old, :archived] and not is_nil(note.held_reason)))
             )

      prepare build(select: [:id, :note_id])
    end

    create :write do
      description "A note's new version, written only by the note's own add and edit."
      accept [:number, :text, :summary, :what_changed, :left_out, :dated_on, :cleaning_id, :by_id]
    end
  end

  policies do
    policy action(:write) do
      authorize_if accessing_from(MishkaAutomation.KnowledgeNote, :versions)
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

    attribute :number, :integer do
      allow_nil? false
      public? true
      constraints min: 1
    end

    attribute :text, :string do
      allow_nil? false
      public? true
      constraints max_length: 200_000, trim?: false, allow_empty?: false
    end

    attribute :summary, :string do
      public? true
      constraints max_length: 1000
    end

    attribute :what_changed, :string do
      public? true
      constraints max_length: 300
    end

    attribute :left_out, {:array, :map} do
      public? true

      description "What the cleaners left out of a captured text (`MishkaAutomation.Knowledge.LeftOut`): each with its `text`, the reason in `why`, the cleaner's key in `by`, in `at` how many blocks stand before its place, and `back` once a person brought it back. None for a text nobody cleaned."
    end

    attribute :dated_on, :date do
      public? true

      description "The day the page or the message bears, when it has one. The day it was read is this version's own."
    end

    attribute :cleaning_id, :uuid do
      description "Which 'Clean what is here' of its memory wrote this version (`MishkaAutomation.Knowledge.Tidy`), so it can be undone."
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

    belongs_to :note, MishkaAutomation.KnowledgeNote do
      allow_nil? false
      public? true
      read_action :of_version
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "Who wrote it; none when the system did."
    end
  end

  calculations do
    calculate :old, :boolean, expr(number < note.version_number) do
      public? true
      description "Whether a newer version was kept."
    end
  end

  identities do
    identity :one_number, [:note_id, :number]
  end
end
