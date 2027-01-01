# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.System do
  @moduledoc """
  A memory system: the store a memory's pieces are kept and searched in (`docs/knowledge.md`,
  "The store"), picked in the memory form's "Where the notes are kept". The built-in one is
  Postgres (`MishkaAutomation.Knowledge.System.Postgres`); an extension adds another, a vector
  database for one, on `"automation:memory"` (`MishkaAutomation.Plugins`, kind `:memory_systems`),
  and everything else stays Knowledge's: the notes, their items, scopes, sharing, the run record
  and the one door of search.

      defmodule MyExtension.Knowledge.Qdrant do
        use MishkaAutomation.Knowledge.System,
          key: "my_extension.qdrant",
          label: "Qdrant",
          store: "a Qdrant collection",
          summary: "Keeps pieces and vectors in a Qdrant collection per site.",
          settings: MyExtension.Knowledge.Qdrant.Settings

        @impl true
        def keep(pieces, context), do: MyExtension.Qdrant.replace(context.site_id, context.item_id, pieces)

        @impl true
        def search(%{words: words, vector: vector, filter: filter, limit: limit}, context),
          do: MyExtension.Qdrant.query(context.site_id, words, vector, filter, limit)

        @impl true
        def read(item_ids, context), do: MyExtension.Qdrant.pieces(context.site_id, item_ids)

        @impl true
        def forget(item_ids, context), do: MyExtension.Qdrant.delete(context.site_id, item_ids)
      end

  The four calls, the board's "save a note, search, read one note and forget one":

    * `keep(pieces, %{site_id:, item_id:})`: the item's pieces as they are now, each a map of
      `hash`, `place`, `text`, `title`, `heading_path`, `overlap`, `language`, `tokens` and the
      copies the filter reads (`item_id`, `memory_id`, `scope`, `project_id`, `workflow_id`,
      `run_id`, `step_id`, `owner_id`, `reach`). They replace the item's pieces; a piece whose
      `hash` it holds already may keep its row. One whose `same` (what it says, whatever its item's title) another item of its
      memory keeps for the same readers need not be kept twice (the context's `note_id` is nil for a
      linked record, which shares nothing). Answers `{:ok, %{written:, kept:, dropped:}}`.
    * `search(%{words:, question:, vector:, filter:, limit:}, %{site_id:, reader:})`: its best
      pieces, at most `limit`, best first, each with an `id` it chose and the fields `keep/2`
      was handed. `words` is the question's text, `question` its parsed
      `MishkaAutomation.Knowledge.Question`, `vector` the question in the site's live embedding
      space (nil when the site has none). **`filter` (`MishkaAutomation.Knowledge.System.Filter`)
      is applied before anything is ranked**: a piece it does not match is never a candidate,
      so a strict reader still gets `limit` pieces it may read.
    * `read(item_ids, %{site_id:})`: the pieces of those items, in their place order.
    * `forget(item_ids, %{site_id:})`: every piece of those items is gone.

  Each answers `{:error, term}` when its store cannot. A system keeps nothing Knowledge has not
  handed it and calls no model: an embedder's vectors are the site's
  (`MishkaAutomation.Knowledge.Embedding`).

  ## Never trusted

  A store's answer is checked before it is fused: a piece the reader's filter does not match is
  dropped and told on `[:mishka_cms, :automation_knowledge, :plugin, :dropped]`, and every
  candidate's item is read again as the reader in Postgres, the truth of what may be found (its
  memory, scope and state, `MishkaAutomation.Resources.Checks.KnowledgeReach`). A store with an
  out of date copy costs a hit, never a leak.

  `MishkaAutomation.Test.KnowledgeSystemCase` proves a system with Knowledge's whole search suite.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  require Ash.Query

  alias MishkaAutomation.Knowledge.System.Filter

  @typedoc "What `search/2` is asked."
  @type query :: %{
          words: String.t(),
          question: MishkaAutomation.Knowledge.Question.t(),
          vector: [float()] | nil,
          filter: Filter.t(),
          limit: pos_integer()
        }

  guardedstruct do
    field :store, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=80])",
      doc:
        "Where it keeps the pieces, in a few words (the chip's second half); the label when none."

    callback :keep,
             [pieces :: [map()], context :: map()],
             {:ok,
              %{
                required(:written) => non_neg_integer(),
                required(:kept) => non_neg_integer(),
                required(:dropped) => non_neg_integer(),
                optional(:elsewhere) => non_neg_integer()
              }}
             | {:error, term()},
             doc:
               "Replaces the item's pieces with `pieces`. `elsewhere` counts those another note of the memory keeps already."

    callback :search, [query :: query(), context :: map()], {:ok, [map()]} | {:error, term()},
      doc: "Its best pieces for the query, filtered before they are ranked."

    callback :read,
             [item_ids :: [String.t()], context :: map()],
             {:ok, [map()]} | {:error, term()}, doc: "The pieces of these items, in their order."

    callback :forget, [item_ids :: [String.t()], context :: map()], :ok | {:error, term()},
      doc: "Forgets every piece of these items."
  end

  @doc "The system of `key`, the built-in one included."
  @spec fetch(String.t() | nil) :: {:ok, module()} | :error
  def fetch(key), do: MishkaAutomation.Plugins.fetch(:memory_systems, key)

  @doc """
  The system that keeps the pieces of `memory_id`: the built-in one, with no query, while no
  plugin added another; else the memory's `system` (one read), the built-in one for a linked
  source's memory or a key no installed plugin answers.
  """
  @spec of_memory(String.t(), String.t()) :: module()
  def of_memory(site_id, memory_id) do
    case stores() do
      [] ->
        MishkaAutomation.Knowledge.System.Postgres

      stores ->
        MishkaAutomation.KnowledgeMemory
        |> Ash.Query.filter(id == ^memory_id)
        |> Ash.Query.select([:system])
        |> Ash.read_one(tenant: site_id, authorize?: false)
        |> case do
          {:ok, %{system: key}} -> of_key(stores, key)
          _none -> MishkaAutomation.Knowledge.System.Postgres
        end
    end
  end

  @doc "The store of `key` among `stores`, else the built-in one."
  @spec of_key([module()], String.t() | nil) :: module()
  def of_key(stores, key),
    do:
      Enum.find(
        stores,
        MishkaAutomation.Knowledge.System.Postgres,
        &(MishkaAutomation.Plugins.key(&1) == key)
      )

  @doc "The systems a plugin added: every one but the built-in Postgres."
  @spec stores() :: [module()]
  def stores,
    do:
      :memory_systems
      |> MishkaAutomation.Plugins.all()
      |> Enum.reject(&(MishkaAutomation.Plugins.key(&1) == "built_in"))
end
