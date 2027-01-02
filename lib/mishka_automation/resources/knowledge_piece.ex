# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgePiece do
  @moduledoc """
  One piece of a `MishkaAutomation.KnowledgeItem`, what search finds: its text, the heading path
  above it ("Billing > Refunds"), its place in the item, its estimated tokens, how many of its
  first characters repeat the piece before it (`overlap`), its language, a hash of what it is
  indexed by, and a copy of the item's site, memory, scope and reach, so search filters the
  pieces by their own columns before it ranks (#232) with no join to their note.

  `search` is a weighted `tsvector` the database writes, so no action can forget it and a bulk
  insert writes it too: the item's title is weight A, the heading path B and the text D, in the
  text search configuration of the piece's language (`search_config`,
  `MishkaAutomation.Knowledge.Language.search_config/1`). Its storage is `MAIN`, so it stays in
  the row: a piece of 300 words fills a row past Postgres' 2 KB, which moves the largest column,
  the `tsvector`, out to the TOAST table, and the words arm then fetched it there again for its
  recheck, its rank and each word of its coverage. With `MAIN` the text moves out first. On
  60,000 pieces of 300 words, ranking a common word's 13,000 matches took 74 ms out of the row
  and 19 ms in it (#248).

  The table is hash-partitioned by `site_id` (eight partitions, ADR 0037, proved in #229): a
  query names its site and reads one partition, and each partition has its own GIN indexes: one
  of the pieces in `simple` and one of every other config, so the `simple` arm of a question on a
  site written in a language Postgres stems reads a small index, not the whole one again (#248).
  Its primary key is (`id`, `site_id`), which Postgres asks of a partitioned table, and it has no
  identity: a piece is only ever inserted, moved or deleted by the index job
  (`MishkaAutomation.Knowledge.Index`), never upserted. Its `site_id` has no foreign key: the
  generator writes one as an `ALTER COLUMN` when the sites table comes later in the same
  migration, which Postgres refuses on a partition key, and a piece cannot outlive its item
  (`item_id`, `on_delete: :delete`), whose own key is the site's.

  Pieces are read by whoever reads their memory and scope
  (`MishkaAutomation.Resources.Checks.KnowledgeReach`); they are written only by the system.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [MishkaAutomation.Resources.Fragments.KnowledgePieceAdmin]

  alias MishkaAutomation.Knowledge.NoteScope
  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @table "mishka_automation_knowledge_pieces"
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
  @kept [
    :item_id,
    :memory_id,
    :place,
    :text,
    :title,
    :heading_path,
    :tokens,
    :overlap,
    :hash,
    :same,
    :language,
    :search_config,
    :scope,
    :project_id,
    :workflow_id,
    :run_id,
    :step_id,
    :owner_id,
    :reach
  ]

  postgres do
    table @table
    repo Application.compile_env!(:mishka_cms_core, :repo)
    create_table_options "PARTITION BY HASH (site_id)"

    references do
      reference :site, ignore?: true
      reference :item, on_delete: :delete
      reference :memory, on_delete: :delete
      reference :project, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :run, on_delete: :nilify
      reference :owner, on_delete: :delete
    end

    custom_statements do
      statement :partitions do
        up MishkaAutomation.Knowledge.Partitions.up(@table)
        down MishkaAutomation.Knowledge.Partitions.down(@table)
      end

      statement :search_function do
        up """
        CREATE OR REPLACE FUNCTION #{@table}_search() RETURNS trigger LANGUAGE plpgsql AS $fn$
        BEGIN
          NEW.search :=
            setweight(to_tsvector(NEW.search_config::regconfig, coalesce(NEW.title, '')), 'A') ||
            setweight(to_tsvector(NEW.search_config::regconfig, array_to_string(NEW.heading_path, ' ')), 'B') ||
            setweight(to_tsvector(NEW.search_config::regconfig, coalesce(NEW.text, '')), 'D');
          RETURN NEW;
        END
        $fn$
        """

        down "DROP FUNCTION IF EXISTS #{@table}_search()"
      end

      statement :search_trigger do
        up """
        CREATE TRIGGER #{@table}_search BEFORE INSERT OR UPDATE OF title, heading_path, text, search_config
          ON #{@table} FOR EACH ROW EXECUTE FUNCTION #{@table}_search()
        """

        down "DROP TRIGGER IF EXISTS #{@table}_search ON #{@table}"
      end

      statement :search_inline do
        up "ALTER TABLE #{@table} ALTER COLUMN search SET STORAGE MAIN"
        down "ALTER TABLE #{@table} ALTER COLUMN search SET STORAGE EXTENDED"
      end
    end

    custom_indexes do
      index [:item_id, :site_id, :place], all_tenants?: true
      index [:memory_id, :site_id], all_tenants?: true
      index [:memory_id, :same], all_tenants?: true

      index [:memory_id],
        where: "also <> '{}'",
        name: "mishka_automation_knowledge_pieces_also_index",
        all_tenants?: true

      index [:project_id], where: "project_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true

      index [:search],
        using: "gin",
        where: "search_config <> 'simple'",
        name: "mishka_automation_knowledge_pieces_search_index",
        all_tenants?: true

      index [:search],
        using: "gin",
        where: "search_config = 'simple'",
        name: "mishka_automation_knowledge_pieces_search_simple_index",
        all_tenants?: true
    end
  end

  actions do
    read :engine_read do
      description "The system's read behind records of several sites a person already read: the pieces of their notes."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :read do
      description "The pieces of the person's own site they may read."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :every_site do
      description "The pieces of every site a master may read."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_item do
      description "The pieces of one item, in their order: what the note page shows as its pieces."
      argument :item_id, :uuid, allow_nil?: false
      filter expr(item_id == ^arg(:item_id))
      prepare build(sort: [place: :asc])
      pagination offset?: true, countable: true, default_limit: 50, required?: false
    end

    create :keep do
      description "Keeps a new piece: the index job's own, in one insert for an item."
      accept @kept
      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
    end

    update :move do
      description "Moves kept pieces to their new places, by their hash's place in `hashes`: the index job's own, in one update."
      accept []
      argument :hashes, {:array, :string}, allow_nil?: false

      change atomic_update(
               :place,
               expr(fragment("array_position(?::text[], ?) - 1", ^arg(:hashes), hash))
             )
    end

    update :restamp do
      description "Gives an item's kept pieces the item's memory, scope and ids once its note moved or was placed: the index job's own, in one update."
      accept [:memory_id, :scope, :project_id, :workflow_id, :run_id, :step_id, :owner_id]
    end

    update :shared do
      description "Adds an item to the ones whose text says the same as these pieces, or takes it out: the index job's own, in one update."
      accept []
      argument :item_id, :uuid, allow_nil?: false
      argument :too, :boolean, allow_nil?: false

      change atomic_update(
               :also,
               expr(
                 if ^arg(:too),
                   do:
                     fragment(
                       "array_append(array_remove(?, ?), ?)",
                       also,
                       type(^arg(:item_id), :uuid),
                       type(^arg(:item_id), :uuid)
                     ),
                   else: fragment("array_remove(?, ?)", also, type(^arg(:item_id), :uuid))
               ),
               cast_atomic?: false
             )
    end

    update :alone do
      description "Forgets the items that say the same as these pieces, once those keep pieces of their own again: in one update."
      accept []
      change set_attribute(:also, [])
    end

    destroy :drop do
      description "Deletes pieces that left their item: the index job's and a note's withdraw, in one delete."
    end
  end

  policies do
    policy action([:engine_read, :keep, :move, :restamp, :shared, :alone, :drop]) do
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
      authorize_if {KnowledgeReach, of: :piece}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :place, :integer do
      allow_nil? false
      public? true
      description "Its place in its item, from 0."
    end

    attribute :text, :string, allow_nil?: false, public?: true
    attribute :title, :string, public?: true, description: "Its item's title."

    attribute :heading_path, {:array, :string} do
      allow_nil? false
      public? true
      default []
    end

    attribute :tokens, :integer, allow_nil?: false, public?: true, default: 0

    attribute :overlap, :integer do
      allow_nil? false
      public? true
      default 0
      description "How many of its first characters repeat the end of the piece before it."
    end

    attribute :hash, :string do
      allow_nil? false
      public? true
      constraints max_length: 64

      description "The SHA-256 of its title, heading path, text and language: what decides whether a new cut keeps it."
    end

    attribute :same, :string do
      public? true
      constraints max_length: 64

      description "The SHA-256 of what it says, its heading path and text, whatever its item's title: the same one is kept once in a memory for everyone who may read it."
    end

    attribute :also, {:array, :uuid} do
      allow_nil? false
      public? true
      default []

      description "The other items of its memory, for the same readers, whose text says the same: they keep no piece of their own for it."
    end

    attribute :language, :string, public?: true, constraints: [max_length: 16]

    attribute :search_config, :string do
      allow_nil? false
      public? true
      default "simple"
      constraints max_length: 32
    end

    attribute :search, AshPostgres.Tsvector, writable?: false, public?: false

    attribute :scope, :atom do
      allow_nil? false
      public? true
      default :site
      constraints one_of: NoteScope.scopes()
    end

    attribute :step_id, :string, public?: true, constraints: [max_length: 120]

    attribute :reach, {:array, :string} do
      allow_nil? false
      public? true
      default []
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      primary_key? true
      attribute_public? false
      public? true
    end

    belongs_to :item, MishkaAutomation.KnowledgeItem, allow_nil?: false, public?: true
    belongs_to :memory, MishkaAutomation.KnowledgeMemory, allow_nil?: false, public?: true
    belongs_to :project, MishkaAutomation.Project, public?: true
    belongs_to :workflow, MishkaAutomation.Workflow, public?: true
    belongs_to :run, MishkaAutomation.Run, public?: true

    belongs_to :owner, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    has_many :vectors, MishkaAutomation.KnowledgeVector do
      destination_attribute :piece_id
      public? true

      description "Its vector in each embedding space of its site (`MishkaAutomation.KnowledgeSpace`)."
    end
  end

  calculations do
    calculate :embedded, :boolean, expr(exists(vectors, space.state == :live)) do
      description "Whether the piece has its vector in the site's live space: what the note page shows as done or embedding."
      public? true
    end

    calculate :sent_bytes,
              :integer,
              expr(
                fragment(
                  "octet_length(?) + octet_length(coalesce(?, '')) + octet_length(array_to_string(?, ' > ')) + 5",
                  text,
                  title,
                  heading_path
                )
              ) do
      description "The size in bytes of what a model reads of the piece: its title and headings above its text (`MishkaAutomation.Knowledge.Embedding.text/2`)."
    end

    calculate :bytes, :integer, expr(fragment("octet_length(?)", text)) do
      description "The size of the piece's text in bytes: what the built-in system's drawer adds up as its size."
      public? true
    end
  end
end
