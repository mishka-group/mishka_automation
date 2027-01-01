# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Numbers do
  @moduledoc """
  The numbers of the Knowledge page (#233), each from one function, each read as the person who
  looks, so a number counts only what they may read (the resources' own policies, filtered before
  anything is counted):

    * `notes/2`: the notes that are not archived, by scope (the Scopes rings), how many scopes
      hold one, and the open share requests the person may read (Asking to be shared, #235): a
      person who may share notes counts every one, anyone else their own; two queries;
    * `pieces/2`: the pieces search reads, and how many of them have a vector in the site's live
      space (none until an embedder is set: "full text only"); one query, and a read of the
      site's spaces when the node does not keep them (`Knowledge.Spaces`);
    * `size/3`: the bytes the built-in system keeps, its pieces' text and their vectors, for the
      drawer; one query;
    * `searches/2`: the searches of the site's day, how many found something, and their usual time (the
      average of the timed ones); one query;
    * `reads/2`: the notes runs read on the site's day, "Read by runs today"'s count; one query;
    * `kinds/3`: the notes of each kind filter word, for the Notes cards' segments, kept to the
      memory, scope, person and run the page filters by; one query.

  A person counts their own site, a master the site they picked. With `site_id` nil a master counts
  every site at once (`MishkaAutomation.Scope.reading/3`) with the same number of queries whatever the
  number of sites: "today" is then the day on the clock of the page, and `pieces/2` reads the live
  spaces of every site in one read more.
  """

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Knowledge.{NoteForm, NoteScope, Spaces}
  alias MishkaAutomation.{KnowledgeNote, KnowledgePiece, KnowledgeRead, KnowledgeSearch}
  alias MishkaAutomation.KnowledgeShareRequest
  alias MishkaAutomation.{Scope, SiteClock}

  @typedoc "The notes' numbers: `by_scope` holds every scope, 0 when it holds none."
  @type notes :: %{
          total: non_neg_integer(),
          scopes: non_neg_integer(),
          waiting: non_neg_integer(),
          by_scope: %{atom() => non_neg_integer()}
        }

  @doc "The notes of `site_id` that `actor` may read, by scope; see the moduledoc."
  @spec notes(map(), String.t() | nil) :: notes()
  def notes(actor, site_id) do
    aggregates =
      Enum.map(NoteScope.scopes(), fn scope ->
        {scope, :count, query: Ash.Query.filter(KnowledgeNote, scope == ^scope)}
      end)

    counts =
      KnowledgeNote
      |> Scope.reading(actor, site_id)
      |> Ash.aggregate!(aggregates)
      |> Map.new(fn {key, count} -> {key, count || 0} end)

    by_scope = Map.take(counts, NoteScope.scopes())

    %{
      total: by_scope |> Map.values() |> Enum.sum(),
      scopes: Enum.count(by_scope, fn {_scope, count} -> count > 0 end),
      waiting: waiting(actor, site_id),
      by_scope: by_scope
    }
  end

  # The open share requests the person may read: a decider's every one, anyone else's their own.
  defp waiting(actor, site_id) do
    KnowledgeShareRequest
    |> Scope.reading(actor, site_id)
    |> Ash.Query.filter(state == :open)
    |> Ash.count!()
  end

  @doc """
  The pieces of `site_id` that `actor` may read and how many have a vector in the site's live
  space: `embedded` is `nil` while no space is live, which the page says as "full text only", and
  `failure` is why the live space does not embed now, nil when it does. Of every site, `failing` is how
  many sites' live spaces do not embed now, and `models` the embedding models of all of them.
  """
  @spec pieces(map(), String.t() | nil) :: %{
          required(:count) => non_neg_integer(),
          required(:embedded) => non_neg_integer() | nil,
          required(:failure) => String.t() | nil,
          optional(:failing) => non_neg_integer(),
          optional(:models) => [String.t()]
        }
  def pieces(actor, nil) do
    spaces = Spaces.every_live()

    KnowledgePiece
    |> Scope.reading(actor, nil)
    |> with_vector(Enum.map(spaces, & &1.id))
    |> Map.merge(%{
      failure: nil,
      failing: Enum.count(spaces, & &1.failure),
      models: spaces |> Enum.map(& &1.model) |> Enum.uniq() |> Enum.sort()
    })
  end

  def pieces(actor, site_id) do
    site_id
    |> Spaces.live()
    |> pieces(actor, site_id)
  end

  defp pieces(nil, actor, site_id),
    do: %{
      count: KnowledgePiece |> Scope.reading(actor, site_id) |> Ash.count!(),
      embedded: nil,
      failure: nil
    }

  defp pieces(%{id: space_id, failure: failure}, actor, site_id) do
    KnowledgePiece
    |> Scope.reading(actor, site_id)
    |> with_vector([space_id])
    |> Map.put(:failure, failure)
  end

  # The pieces of `query` and how many of them have a vector in one of the spaces; nil with no space.
  defp with_vector(query, []), do: %{count: Ash.count!(query), embedded: nil}

  defp with_vector(query, space_ids) do
    embedded = Ash.Query.filter(KnowledgePiece, exists(vectors, space_id in ^space_ids))

    query
    |> Ash.aggregate!([{:count, :count}, {:embedded, :count, query: embedded}])
    |> Map.new(fn {key, count} -> {key, count || 0} end)
  end

  @doc "The models that embed on `site_id`, or those of every site that `pieces/2` read. No query of its own."
  @spec models(String.t() | nil, map()) :: [String.t()]
  def models(nil, pieces), do: Map.get(pieces, :models, [])

  def models(site_id, _pieces) do
    case Spaces.live(site_id) do
      %{model: model} -> [model]
      nil -> []
    end
  end

  @doc """
  Whether a search by meaning can answer on `site_id`, or on any site for none. Until `pieces/2` of every
  site is read it is taken that one can.
  """
  @spec meaning?(String.t() | nil, map()) :: boolean()
  def meaning?(nil, %{models: models}), do: models != []
  def meaning?(nil, _unread), do: true
  def meaning?(site_id, pieces), do: models(site_id, pieces) != []

  @doc """
  How much the built-in system keeps for `site_id`, as `actor` may read it: the bytes of the
  pieces' text and of their vectors in the live space (`embedded` vectors of the space's
  `dimensions`, four bytes a number and eight for the vector's head), for the drawer's Size. One
  query; read when the drawer opens, never with the page's numbers. Of every site, each live space's
  own count of vectors is taken (one read more).
  """
  @spec size(map(), String.t() | nil, non_neg_integer() | nil) :: non_neg_integer()
  def size(actor, site_id, embedded) do
    %{sum: text} =
      KnowledgePiece
      |> Scope.reading(actor, site_id)
      |> Ash.aggregate!({:sum, :sum, field: :bytes})

    (text || 0) + kept_vectors(site_id, embedded)
  end

  defp kept_vectors(nil, _embedded),
    do: Enum.sum_by(Spaces.every_live(), &vectors(&1, &1.embedded))

  defp kept_vectors(site_id, embedded), do: site_id |> Spaces.live() |> vectors(embedded)

  defp vectors(%{dimensions: dimensions}, embedded)
       when is_integer(dimensions) and is_integer(embedded),
       do: embedded * (dimensions * 4 + 8)

  defp vectors(_space, _embedded), do: 0

  @doc """
  The searches of `site_id` today, on its clock, that `actor` may see: how many, how many found something,
  `found` as a whole percent of them (`nil` with none), and `usual_ms`, their average time.
  """
  @spec searches(map(), String.t() | nil) :: %{
          count: non_neg_integer(),
          found: non_neg_integer() | nil,
          usual_ms: non_neg_integer() | nil
        }
  def searches(actor, site_id) do
    today = SiteClock.day_start(site_id)
    of_today = Ash.Query.filter(KnowledgeSearch, inserted_at >= ^today)

    counts =
      KnowledgeSearch
      |> Scope.reading(actor, site_id)
      |> Ash.Query.filter(inserted_at >= ^today)
      |> Ash.aggregate!([
        {:count, :count, query: of_today},
        {:hit, :count, query: Ash.Query.filter(of_today, hits > 0)},
        {:usual_ms, :avg, field: :ms, query: Ash.Query.filter(of_today, not is_nil(ms))}
      ])

    count = counts[:count] || 0

    %{
      count: count,
      found: percent(counts[:hit] || 0, count),
      usual_ms: Reads.whole(counts[:usual_ms])
    }
  end

  @doc "The notes runs of `site_id` read today, on its clock, as `actor` may see them."
  @spec reads(map(), String.t() | nil) :: non_neg_integer()
  def reads(actor, site_id) do
    today = SiteClock.day_start(site_id)

    KnowledgeRead
    |> Scope.reading(actor, site_id)
    |> Ash.Query.filter(inserted_at >= ^today and outcome == :read)
    |> Ash.count!()
  end

  @doc """
  The notes of `site_id` that `actor` may read of each kind filter word
  (`MishkaAutomation.Knowledge.NoteForm.kind_words/0`), and `"all"`, kept to `filters`: the
  page's `mem` (a memory id), `scope` and `by` (a person's id).
  """
  @spec kinds(map(), String.t() | nil, map()) :: %{String.t() => non_neg_integer()}
  def kinds(actor, site_id, filters) do
    base = filtered(KnowledgeNote, filters)

    aggregates =
      Enum.map(NoteForm.kind_words(), fn word ->
        kinds = NoteForm.kinds(word)
        {word, :count, query: Ash.Query.filter(base, kind in ^kinds)}
      end)

    counts =
      base
      |> Scope.reading(actor, site_id)
      |> Ash.aggregate!(aggregates)
      |> Map.new(fn {word, count} -> {word, count || 0} end)

    Map.put(counts, "all", counts |> Map.values() |> Enum.sum())
  end

  defp filtered(query, filters) do
    query
    |> on(:memory_id, uuid(filters["mem"]))
    |> on(:added_by_id, uuid(filters["by"]))
    |> on(:scope, Enum.find(NoteScope.scopes(), &(Atom.to_string(&1) == filters["scope"])))
    |> read_by(uuid(filters["run"]))
  end

  defp read_by(query, nil), do: query
  defp read_by(query, run_id), do: Ash.Query.filter(query, exists(reads, run_id == ^run_id))

  defp on(query, _field, nil), do: query
  defp on(query, field, value), do: Ash.Query.filter(query, ^[{field, value}])

  defp uuid(value) when is_binary(value) do
    case Ecto.UUID.cast(value) do
      {:ok, uuid} -> uuid
      :error -> nil
    end
  end

  defp uuid(_value), do: nil

  @doc """
  `part` of `whole` as a whole percent, `nil` of nothing. Rounded down, so 100% is all of them.

      iex> MishkaAutomation.Knowledge.Numbers.percent(87, 100)
      87
      iex> MishkaAutomation.Knowledge.Numbers.percent(299, 300)
      99
      iex> MishkaAutomation.Knowledge.Numbers.percent(0, 0)
      nil
  """
  @spec percent(non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def percent(_part, 0), do: nil
  def percent(part, whole), do: div(part * 100, whole)
end
