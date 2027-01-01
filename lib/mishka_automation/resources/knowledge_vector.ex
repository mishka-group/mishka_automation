# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeVector do
  @moduledoc """
  The vector of one `MishkaAutomation.KnowledgePiece` in one `MishkaAutomation.KnowledgeSpace`
  (an embedder's model on a site): what the `meaning` arm of search ranks
  (`MishkaAutomation.Knowledge.Retriever.Meaning`). Apart from the pieces, so a new space is
  built beside the live one and an edit that keeps a piece keeps its vector.

  Vectors of every size live in one `vector` column with no size (pgvector's own answer for
  several models in one table), and each size the plan names (`sizes/0`: 384, 512, 768, 1024,
  1536 and 3072) has a partial HNSW index of the vector as `halfvec`, which halves the index and
  lifts pgvector's 2,000 limit for an index to 4,000. A model of another size is searched
  exactly, with no index, and Settings says so before it is picked (`indexed?/1`).

  The table is hash-partitioned by `site_id`, eight ways, as the pieces are (ADR 0037, proved in
  #229): a query names its site and reads one partition. Its key is (`id`, `site_id`); its
  piece is a foreign key of (`piece_id`, `site_id`), so a deleted piece takes its vectors with
  it, and a deleted space takes its own. A vector is written only by the embed job
  (`MishkaAutomation.Knowledge.Embedding`), deleted with its piece or by a retired space's
  `:purge` job, and read by whoever reads its piece
  (`MishkaAutomation.Resources.Checks.KnowledgeReach`, `of: :vector`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @table "mishka_automation_knowledge_vectors"
  @sizes [384, 512, 768, 1024, 1536, 3072]
  @largest 4000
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

  @doc "The vector sizes with an HNSW index; another size is searched exactly."
  @spec sizes() :: [pos_integer()]
  def sizes, do: @sizes

  @doc "The largest size a vector is kept in: what Postgres can still index."
  @spec largest() :: pos_integer()
  def largest, do: @largest

  @doc """
  The size to ask of a model whose own vectors have `dimensions` numbers: nil while they are kept as
  they are (1,536), the largest size with an index, 3,072, for a larger one (4,096).
  """
  @spec asked_size(pos_integer() | nil) :: pos_integer() | nil
  def asked_size(dimensions) when is_integer(dimensions) and dimensions > @largest,
    do: List.last(@sizes)

  def asked_size(_dimensions), do: nil

  @doc "Whether a space of `dimensions` is searched through an index."
  @spec indexed?(pos_integer() | nil) :: boolean()
  def indexed?(dimensions), do: dimensions in @sizes

  @doc """
  The calculation that ranks vectors of `dimensions` by their cosine distance to a question's
  vector: the size's own (`distance_1024`), whose expression is the one its index is built on,
  or `distance` for a size with no index.
  """
  @spec distance(pos_integer()) :: atom()
  # One atom for each of `@sizes`: the guard lets no other number through.
  # sobelow_skip ["DOS.BinToAtom"]
  def distance(dimensions) when dimensions in @sizes, do: :"distance_#{dimensions}"
  def distance(_dimensions), do: :distance

  postgres do
    table @table
    repo Application.compile_env!(:mishka_cms_core, :repo)
    create_table_options "PARTITION BY HASH (site_id)"

    references do
      reference :site, ignore?: true
      reference :space, on_delete: :delete
      reference :piece, on_delete: :delete, match_with: [site_id: :site_id]
    end

    custom_statements do
      statement :partitions do
        up MishkaAutomation.Knowledge.Partitions.up(@table)
        down MishkaAutomation.Knowledge.Partitions.down(@table)
      end
    end

    custom_indexes do
      index [:space_id, :piece_id], unique: true
      index [:piece_id, :site_id], all_tenants?: true
      index [:space_id], all_tenants?: true

      for size <- @sizes do
        index ["(embedding::halfvec(#{size})) halfvec_cosine_ops"],
          name: "#{@table}_hnsw_#{size}",
          using: "hnsw",
          where: "dimensions = #{size}",
          all_tenants?: true
      end
    end
  end

  actions do
    read :engine_read do
      description "The system's read behind records of several sites a person already read: which of their pieces hold a vector."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :read do
      description "The vectors of the pieces of the person's own site they may read."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "The vectors of every site's pieces, for a master's search of every site."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
    end

    create :keep do
      description "Keeps the vector of one piece in one space: the embed job's own, in one insert for a batch."
      accept [:space_id, :piece_id, :dimensions, :embedding]
      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
    end

    destroy :drop do
      description "Deletes vectors: a retired space's purge job, in one delete."
    end
  end

  policies do
    policy action([:engine_read, :keep, :drop]) do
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
      authorize_if {KnowledgeReach, of: :vector}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :dimensions, :integer do
      allow_nil? false
      public? true
      constraints min: 1, max: @largest
      description "The vector's size, which picks its index."
    end

    attribute :embedding, :vector, allow_nil?: false, public?: true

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

    belongs_to :space, MishkaAutomation.KnowledgeSpace, allow_nil?: false, public?: true
    belongs_to :piece, MishkaAutomation.KnowledgePiece, allow_nil?: false, public?: true
  end

  calculations do
    calculate :distance,
              :float,
              expr(fragment("(? <=> ?::vector)", embedding, ^arg(:query))) do
      description "The cosine distance to a question's vector, 0 to 2, with no index: for an exact sort, and a size `sizes/0` does not name."
      argument :query, :vector, allow_nil?: false
    end

    calculate :distance_384,
              :float,
              expr(
                fragment(
                  "(?::halfvec(384)) <=> (?::vector::halfvec(384))",
                  embedding,
                  ^arg(:query)
                )
              ) do
      description "The cosine distance to a question's vector of 384, 0 to 2: the expression its index is built on."
      argument :query, :vector, allow_nil?: false
    end

    calculate :distance_512,
              :float,
              expr(
                fragment(
                  "(?::halfvec(512)) <=> (?::vector::halfvec(512))",
                  embedding,
                  ^arg(:query)
                )
              ) do
      description "The cosine distance to a question's vector of 512, 0 to 2: the expression its index is built on."
      argument :query, :vector, allow_nil?: false
    end

    calculate :distance_768,
              :float,
              expr(
                fragment(
                  "(?::halfvec(768)) <=> (?::vector::halfvec(768))",
                  embedding,
                  ^arg(:query)
                )
              ) do
      description "The cosine distance to a question's vector of 768, 0 to 2: the expression its index is built on."
      argument :query, :vector, allow_nil?: false
    end

    calculate :distance_1024,
              :float,
              expr(
                fragment(
                  "(?::halfvec(1024)) <=> (?::vector::halfvec(1024))",
                  embedding,
                  ^arg(:query)
                )
              ) do
      description "The cosine distance to a question's vector of 1024, 0 to 2: the expression its index is built on."
      argument :query, :vector, allow_nil?: false
    end

    calculate :distance_1536,
              :float,
              expr(
                fragment(
                  "(?::halfvec(1536)) <=> (?::vector::halfvec(1536))",
                  embedding,
                  ^arg(:query)
                )
              ) do
      description "The cosine distance to a question's vector of 1536, 0 to 2: the expression its index is built on."
      argument :query, :vector, allow_nil?: false
    end

    calculate :distance_3072,
              :float,
              expr(
                fragment(
                  "(?::halfvec(3072)) <=> (?::vector::halfvec(3072))",
                  embedding,
                  ^arg(:query)
                )
              ) do
      description "The cosine distance to a question's vector of 3072, 0 to 2: the expression its index is built on."
      argument :query, :vector, allow_nil?: false
    end
  end
end
