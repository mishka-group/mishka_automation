# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeSpike do
  @moduledoc """
  The ground work of Knowledge (#229): one scratch resource that proves, from running code, what
  the pieces and vectors tables need before they are written: hash partitions by `site_id`, a
  `vector` column with no size and a partial `halfvec` HNSW index per size, and a weighted
  `tsvector` the database keeps, all from `mix ash.codegen`. `MishkaAutomation.KnowledgePiece`
  (#231) took its partitions and its `tsvector`; its vector half stays here as the upstream pin
  until `KnowledgeVector` takes it (#236), and the spike goes then.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.KnowledgeSpike.Row
  end
end

defmodule MishkaAutomation.Test.KnowledgeSpike.Row do
  @moduledoc """
  A row of the spike: a text with its heading, its full text config and a vector of any size.

  The primary key is (`id`, `site_id`), since Postgres requires every unique key of a partitioned
  table to hold its partition key. An identity holds in the database and an upsert on it works,
  but a taken key is reported under the partition's own index name, which AshPostgres cannot match
  to the identity (`unique_index_names` takes only exact names), so it comes back as an unknown
  error: an identity of a partitioned table is for upserts by the system, never for a person's
  input. `search` is written by a trigger from `heading` (weight A) and
  `body` (weight D) in the row's `search_config`, so no action can forget it and a bulk create
  writes it too: AshPostgres writes no generated column, so the generator writes the plain column
  and its GIN index, and the custom statement the trigger.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.KnowledgeSpike,
    otp_app: :mishka_automation,
    data_layer: AshPostgres.DataLayer

  @table "mishka_automation_knowledge_spike_rows"
  @sizes [3, 1024]

  postgres do
    table @table
    repo MishkaAutomation.Repo
    create_table_options "PARTITION BY HASH (site_id)"

    custom_statements do
      statement :partitions do
        up """
        DO $$ BEGIN
          FOR i IN 0..7 LOOP
            EXECUTE format('CREATE TABLE IF NOT EXISTS %I PARTITION OF #{@table} FOR VALUES WITH (MODULUS 8, REMAINDER %s)', '#{@table}_p' || i, i);
          END LOOP;
        END $$;
        """

        down """
        DO $$ BEGIN
          FOR i IN 0..7 LOOP
            EXECUTE format('DROP TABLE IF EXISTS %I', '#{@table}_p' || i);
          END LOOP;
        END $$;
        """
      end

      statement :search_function do
        up """
        CREATE OR REPLACE FUNCTION #{@table}_search() RETURNS trigger LANGUAGE plpgsql AS $fn$
        BEGIN
          NEW.search :=
            setweight(to_tsvector(NEW.search_config::regconfig, coalesce(NEW.heading, '')), 'A') ||
            setweight(to_tsvector(NEW.search_config::regconfig, coalesce(NEW.body, '')), 'D');
          RETURN NEW;
        END
        $fn$
        """

        down "DROP FUNCTION IF EXISTS #{@table}_search()"
      end

      statement :search_trigger do
        up """
        CREATE TRIGGER #{@table}_search BEFORE INSERT OR UPDATE OF heading, body, search_config
          ON #{@table} FOR EACH ROW EXECUTE FUNCTION #{@table}_search()
        """

        down "DROP TRIGGER IF EXISTS #{@table}_search ON #{@table}"
      end
    end

    custom_indexes do
      index [:dimensions]
      index [:search], using: "gin", all_tenants?: true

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
    defaults [:read, :destroy, create: :*, update: :*]

    create :upsert do
      accept [:heading, :body]
      upsert? true
      upsert_identity :one_heading
      upsert_fields [:body]
    end
  end

  changes do
    change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant, on: [:create]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :dimensions, :integer, public?: true
    attribute :embedding, :vector, public?: true
    attribute :heading, :string, public?: true
    attribute :body, :string, public?: true
    attribute :search_config, :string, allow_nil?: false, default: "simple", public?: true
    attribute :search, AshPostgres.Tsvector, writable?: false, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      primary_key? true
      public? true
    end
  end

  calculations do
    calculate :distance_3,
              :float,
              expr(
                fragment("(?::halfvec(3)) <=> (?::vector::halfvec(3))", embedding, ^arg(:query))
              ) do
      argument :query, :vector, allow_nil?: false
    end

    calculate :rank,
              :float,
              expr(fragment("ts_rank_cd(?, to_tsquery('english', ?))", search, ^arg(:query))) do
      argument :query, :string, allow_nil?: false
    end
  end

  identities do
    identity :one_heading, [:heading]
  end
end

defmodule MishkaAutomation.Test.KnowledgeSpike.Actions do
  @moduledoc """
  The spike's rows are a test table, never a hub tool: the hub's coverage test reads every
  domain the suite configures, so the spike says why it is left out. Goes with the spike when
  `KnowledgeVector` lands (#236).
  """

  use MishkaCmsCore.Agent.Actions,
    domains: [MishkaAutomation.Test.KnowledgeSpike],
    skip: [
      {MishkaAutomation.Test.KnowledgeSpike.Row, :all,
       "a test table that proves the piece table's shape (#229), never an agent's"}
    ]
end
