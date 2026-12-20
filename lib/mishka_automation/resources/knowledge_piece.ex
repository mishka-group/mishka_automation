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
  `MishkaAutomation.Knowledge.Language.search_config/1`).

  The table is hash-partitioned by `site_id` (eight partitions, ADR 0037, proved in #229): a
  query names its site and reads one partition, and each partition has its own GIN index. Its
  primary key is (`id`, `site_id`), which Postgres asks of a partitioned table, and it has no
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
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Knowledge.NoteScope
  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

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
    end

    custom_indexes do
      index [:item_id, :site_id, :place], all_tenants?: true
      index [:memory_id, :site_id], all_tenants?: true
      index [:project_id], where: "project_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true
      index [:search], using: "gin", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The pieces of the person's own site they may read."
      primary? true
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

    destroy :drop do
      description "Deletes pieces that left their item: the index job's and a note's withdraw, in one delete."
    end
  end

  policies do
    policy action([:keep, :move, :restamp, :drop]) do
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

    attribute :language, :string, public?: true, constraints: [max_length: 16]

    attribute :search_config, :string do
      allow_nil? false
      public? true
      default "simple"
      constraints max_length: 32
    end

    attribute :search, AshPostgres.Tsvector, writable?: false, public?: true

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
    calculate :rank,
              :float,
              expr(
                fragment(
                  "ts_rank_cd(?, to_tsquery(?::regconfig, ?), 32)",
                  search,
                  search_config,
                  ^arg(:query)
                )
              ) do
      description "How well the piece answers a query text (`MishkaAutomation.Knowledge.Question`), 0 to 1: `ts_rank_cd` in the piece's own config."
      argument :query, :string, allow_nil?: false
    end

    calculate :looked,
              :map,
              expr(
                fragment(
                  "jsonb_build_object('step', count(*) FILTER (WHERE ? = 'step') OVER (), 'run', count(*) FILTER (WHERE ? = 'run') OVER (), 'workflow', count(*) FILTER (WHERE ? = 'workflow') OVER (), 'project', count(*) FILTER (WHERE ? = 'project') OVER (), 'site', count(*) FILTER (WHERE ? = 'site') OVER (), 'personal', count(*) FILTER (WHERE ? = 'personal') OVER ())",
                  scope,
                  scope,
                  scope,
                  scope,
                  scope,
                  scope
                )
              ) do
      description "The matches of each scope among every row of the query, before its limit: search's \"Looked in\"."
    end
  end
end
