# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Retriever do
  @moduledoc """
  One arm of search (`docs/knowledge.md`, "Search"): what finds the best pieces for a question.
  The core's are `words` (full text) and `meaning` (the site's live embedding space, #236); an extension adds
  its own on `"knowledge:retrievers"` (`MishkaAutomation.Plugins`):

      defmodule MyExtension.Knowledge.Titles do
        use MishkaAutomation.Knowledge.Retriever,
          key: "my_extension.titles",
          label: "Titles",
          summary: "Finds the pieces whose title starts with the question."

        @impl true
        def retrieve(base, question, %{limit: limit}) do
          base
          |> Ash.Query.filter(contains(title, ^question.text))
          |> Ash.Query.limit(limit)
          |> Ash.read()
          |> case do
            {:ok, pieces} -> {:ok, %{pieces: pieces, looked_in: nil}}
            {:error, error} -> {:error, error}
          end
        end
      end

  `retrieve/3` is handed `base`, a query on `MishkaAutomation.KnowledgePiece` that already holds
  the reader's filter (its actor, its site, the memories and scopes it may read, the reach tags),
  the question (`MishkaAutomation.Knowledge.Question`) and `%{limit:, reader:, space:, widest:}`
  (`limit` the site's "Pieces each Knowledge search arm answers", `space` nil unless the caller
  pinned an embedding space, as an eval does, `widest` the widest scope a run's reader reads),
  and answers the
  pieces read through `base`, best first, at most `limit`. Reading through `base` is the
  contract: the filter runs in the database before anything is ranked, so a retriever never sees
  a piece its reader may not read. `looked_in` is the count of matches per scope when the arm
  can tell it in the same query, or nil.

  Search runs every arm in one transaction of `planned/2`, so each arm's queries are planned
  for their own values and the HNSW index scans as the site's limits say.

  `ready?/1` (optional, true when not given) says whether it can answer for a site now; the
  meaning arm, for one, waits for the site's live space. `MishkaAutomation.Test.KnowledgeRetrieverCase`
  proves the contract with two sites and two scopes.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  require Ash.Query

  alias MishkaAutomation.Knowledge.Question
  alias MishkaAutomation.Settings.SiteLimits

  @typedoc "What a retriever answers."
  @type answer :: %{pieces: [Ash.Resource.Record.t()], looked_in: map() | nil}

  guardedstruct do
    callback :retrieve,
             [base :: Ash.Query.t(), question :: Question.t(), options :: map()],
             {:ok, answer()} | {:error, term()},
             doc: "Reads the best pieces for `question` through `base`, best first."

    callback :ready?, [site_id :: String.t()], boolean(),
      doc: "Whether it can answer for the site now; true when not given.",
      optional: true
  end

  @doc """
  The pieces of `ids` read through `base` (so through the reader's filter once more), in the
  order of `ids`: what an arm that ranked narrow rows first answers. One query; a piece the
  filter refuses is left out.
  """
  @spec in_order(Ash.Query.t(), [String.t()]) ::
          {:ok, [Ash.Resource.Record.t()]} | {:error, term()}
  def in_order(_base, []), do: {:ok, []}

  def in_order(base, ids) do
    case base |> Ash.Query.filter(id in ^ids) |> Ash.read() do
      {:ok, pieces} ->
        by_id = Map.new(pieces, &{&1.id, &1})
        {:ok, for(id <- ids, piece = by_id[id], piece != nil, do: piece)}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  Runs `fun` (the arms of one search of `site_id`) in one transaction whose settings are the
  search's own, and answers what it answered:

    * `plan_cache_mode = force_custom_plan`: each query is planned for its own values. A
      prepared statement run five times is otherwise planned once for any value, and that plan
      neither knows the site (so it cannot read one partition at plan time) nor the question's
      vector (so it cannot read the HNSW index): on 200,000 pieces the arms took 1.2 to 1.5 s
      that way, against 0.15 to 0.35 s planned for their values (#245);
    * `hnsw.ef_search`, the site's "Candidates the meaning index looks at"
      (`MishkaAutomation.Settings.SiteLimits.knowledge_ef_search/1`), and
      `hnsw.iterative_scan = relaxed_order`, so an index scan that a filter leaves short reads on,
      until it saw `hnsw.max_scan_tuples` vectors (20,000), whosever they are.

  With no site (a master's search of every site) the candidates are what every site has unless it set its
  own. Three round trips: the transaction's start, one `set_config` of all three, its end.
  """
  @spec planned(String.t() | nil, (-> result)) :: result when result: term()
  def planned(site_id, fun) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)

    {:ok, result} =
      repo.transaction(fn ->
        repo.query!(
          "SELECT set_config('plan_cache_mode', 'force_custom_plan', true), set_config('hnsw.ef_search', $1, true), set_config('hnsw.iterative_scan', 'relaxed_order', true)",
          [site_id |> SiteLimits.knowledge_ef_search() |> Integer.to_string()]
        )

        fun.()
      end)

    result
  end

  @doc "Whether `retriever` answers for `site_id` now."
  @spec ready?(module(), String.t()) :: boolean()
  def ready?(retriever, site_id),
    do: not function_exported?(retriever, :ready?, 1) or retriever.ready?(site_id) == true
end
