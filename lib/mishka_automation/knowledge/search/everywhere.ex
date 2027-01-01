# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Search.Everywhere do
  @moduledoc """
  A master's search of every site at once: Find by meaning on Knowledge while All sites is picked. A
  search of one site is `MishkaAutomation.Knowledge.Search`; its arms, its fusion and its hits are the
  same here, and each hit carries the `site_id` of its note.

      {:ok, result} = Everywhere.run("how long does a refund take", master, limit: 8)

  ## What it reads

  The pieces are read through `:master_read` of `MishkaAutomation.KnowledgePiece`, as the master and under
  the same policy as on one site, so another person's own note is never found, counted or hinted at. Two
  queries find by words, whatever the number of sites, in the languages of all of them.

  ## Meaning, one model at a time

  Two models' vectors cannot be compared, so the sites' live spaces are put together by their embedder,
  model and size (`models/1`) and each group is one arm (`Retriever.Meaning.across/5`). The question is
  embedded once a group, through the provider of one of its sites: the master site when it is among
  them, else the one with the most vectors, whose usage and budgets it counts for. The three largest
  groups are asked. The sites of the others, and those with no space, are searched by words alone, and
  `said` names them.

  ## What is left out, and said

    * **A site whose plugins refuse the question.** The plugins of `"knowledge:search:before"` are asked
      once a site, each handed a reader of that site (its `memory_ids` are empty: nothing was read yet).
      A site they refuse, or whose plugins fail, is not searched. Where they ask another question than most
      sites do, that site is left out too. Those of `"knowledge:search:after"` are handed the hits of one
      site at a time; where one fails, that site's hits are dropped.
    * **Memories a plugin's store keeps** (`MishkaAutomation.Knowledge.System`): a store answers for one
      site, so they are found with that site picked.

  No reranker orders the hits, and no row is kept of the search (`MishkaAutomation.KnowledgeSearch` is one
  site's), so it is in no site's numbers.

  ## Telemetry

  The span of `MishkaAutomation.Knowledge.Search.span_event/0` with `site_id: nil`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Knowledge.{Reader, Retriever, Search, Source, Spaces}
  alias MishkaAutomation.Knowledge.Retriever.{Meaning, Words}
  alias MishkaAutomation.Knowledge.System, as: MemorySystem

  alias MishkaAutomation.{
    KnowledgeItem,
    KnowledgeMemory,
    KnowledgePiece,
    Plugins,
    Scope
  }

  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaInstaller.Event.ModuleStateCompiler

  @models 3
  @named 5

  @doc """
  Searches `question` on every active site as `master`: `{:ok, result}` as
  `MishkaAutomation.Knowledge.search/3` answers, with `search_id` nil, or `{:error, sentence}` when every
  site refused it or `master` is no master. `opts`: `:limit`, the hits answered, 8 unless named.
  """
  @spec run(String.t(), map(), keyword()) :: {:ok, Search.result()} | {:error, String.t()}
  def run(question, master, opts \\ [])

  def run(question, %{site_id: nil} = master, opts) do
    master = AccessPermissions.with_permissions(master)
    start = %{site_id: nil, caller: :page}

    :telemetry.span(Search.span_event(), start, fn ->
      case question |> asked(master, opts) |> answered(master) do
        {:ok, found} = answer ->
          {answer, %{hits: length(found.hits), arms: length(found.arms), dropped: found.dropped},
           Map.put(start, :mode, found.mode)}

        {:error, _sentence} = refused ->
          {refused, %{hits: 0, arms: 0, dropped: 0}, Map.put(start, :mode, :refused)}
      end
    end)
  end

  def run(_question, _not_a_master, _opts), do: {:error, "Name the site to search."}

  # The question as most sites' plugins leave it, and the sites that refuse it or ask another.
  defp asked(question, master, opts) do
    sites = Enum.sort_by(SiteState.get_active_sites(), & &1.name)

    case ModuleStateCompiler.event_module(Search.before_event()) do
      nil ->
        with {:ok, question, options, _left_out} <-
               Search.asked(question, reader(master, nil), opts),
             do: {:ok, %{question: question, options: options, sites: sites, without: []}}

      _plugins ->
        sites
        |> Enum.map(&{&1, Search.asked(question, reader(master, &1.id), opts)})
        |> agreed()
    end
  end

  defp agreed(answers) do
    answers
    |> Enum.filter(&match?({_site, {:ok, _question, _options, _left_out}}, &1))
    |> Enum.group_by(fn {_site, {:ok, question, options, _out}} -> {question, options} end)
    |> Enum.max_by(fn {_asked, sites} -> length(sites) end, fn -> nil end)
    |> case do
      nil ->
        {:refused,
         Enum.find_value(answers, gettext("No site is active."), fn {_site, {:refused, _, said}} ->
           said
         end)}

      {{question, options}, agreeing} ->
        kept = Enum.map(agreeing, &elem(&1, 0))
        without = Enum.map(answers, &elem(&1, 0)) -- kept
        {:ok, %{question: question, options: options, sites: kept, without: without}}
    end
  end

  defp answered({:refused, sentence}, _master), do: {:error, sentence}
  defp answered({:refused, _why, sentence}, _master), do: {:error, sentence}

  defp answered({:ok, %{question: %{tsquery: nil}} = asked}, _master),
    do: {:ok, result([], [], 0, unsearched(asked.without))}

  defp answered({:ok, %{question: question, options: options} = asked}, master) do
    base = base(master, asked.without)
    groups = Spaces.every_live() |> among(asked.sites) |> models() |> vectors(question, master)

    arms =
      Retriever.planned(nil, fn ->
        by_words(base, question, asked.sites) ++ by_meaning(base, groups, master)
      end)

    {hits, refused} =
      arms
      |> Search.fuse(Search.weights(question, nil))
      |> Search.hits(reads(master), {options.limit, options.passage})

    {hits, dropped, failed} = plugged(hits, refused, question, base, master, asked.sites)

    said =
      unsearched(asked.without ++ failed) ++
        words_only(groups, asked.sites, master) ++ stored(asked.sites, master)

    {:ok, hits |> Search.weakened(question) |> result(arms, dropped, said)}
  end

  defp result(hits, arms, dropped, said) do
    keys = arms |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    %{
      mode: if("meaning" in keys, do: :hybrid, else: :words),
      hits: hits,
      looked_in: arms |> Enum.find_value(%{}, fn {_key, answer} -> answer.looked_in end),
      arms: keys,
      dropped: dropped,
      reranked: false,
      said: if(said != [], do: Enum.join(said, " ")),
      search_id: nil
    }
  end

  # Every site's pieces the master may read, without the sites that are left out.
  defp base(master, []) do
    KnowledgePiece
    |> Scope.reading(master, nil)
    |> Search.findable(Reader.tags(master))
  end

  defp base(master, without) do
    ids = Enum.map(without, & &1.id)
    master |> base([]) |> Ash.Query.filter(site_id not in ^ids)
  end

  defp by_words(base, question, sites) do
    languages = sites |> Enum.flat_map(&Languages.site(&1.id)) |> Enum.uniq()
    options = %{languages: languages, limit: SiteLimits.knowledge_candidates(nil)}

    with true <- Words in Plugins.all(:knowledge_retrievers),
         {:ok, answer} <- Words.retrieve(base, question, options) do
      [{"words", answer}]
    else
      _none -> []
    end
  end

  defp by_meaning(base, groups, master) do
    for %{spaces: spaces, vector: {:ok, vector}} <- groups,
        {:ok, answer} <- [
          Meaning.across(base, spaces, vector, master, SiteLimits.knowledge_candidates(nil))
        ],
        do: {"meaning", answer}
  end

  defp among(spaces, sites) do
    ids = MapSet.new(sites, & &1.id)

    Enum.filter(
      spaces,
      &(is_integer(&1.dimensions) and &1.embedded > 0 and MapSet.member?(ids, &1.site_id))
    )
  end

  @doc """
  `spaces`, each one site's live one, put together by what makes their vectors comparable: the embedder,
  its model, the size and the embedder's own settings but for the provider each site names. The group
  with the most vectors comes first, and in each the space whose provider is asked first: the master
  site's, then the one with the most vectors.
  """
  @spec models([map()]) :: [[map(), ...]]
  def models(spaces) do
    spaces
    |> Enum.group_by(
      &{&1.embedder, &1.model, &1.dimensions, Map.delete(&1.settings || %{}, "provider")}
    )
    |> Map.values()
    |> Enum.map(fn group ->
      Enum.sort_by(group, &{not SiteState.master_site?(&1.site_id), -&1.embedded, &1.site_id})
    end)
    |> Enum.sort_by(&{-Enum.sum_by(&1, fn space -> space.embedded end), hd(&1).id})
  end

  # The question's vector in each of the groups that are asked, outside the arms' transaction.
  defp vectors(groups, question, master) do
    case Meaning in Plugins.all(:knowledge_retrievers) do
      true ->
        groups
        |> Enum.take(@models)
        |> Enum.map(fn [space | _others] = spaces ->
          who = Reader.who(reader(master, space.site_id))
          %{spaces: spaces, vector: Meaning.vector(space, question.text, who)}
        end)

      false ->
        []
    end
  end

  defp reads(master) do
    %{
      items: &(KnowledgeItem |> Scope.reading(master, nil) |> Search.items_of(&1)),
      allowed: &allowed(&1, master)
    }
  end

  # Each site's linked records are read again as the master on that site, notes as they are.
  defp allowed(hits, master) do
    refused =
      hits
      |> Enum.filter(&is_binary(&1.record_id))
      |> Enum.group_by(& &1.site_id)
      |> Enum.flat_map(fn {site_id, hits} ->
        hits |> Source.allowed(reader(master, site_id)) |> elem(1)
      end)

    {hits -- refused, refused}
  end

  # The plugins after a search, one site's hits at a time: the hits they leave, how many they and the
  # sources dropped, and the sites where one failed.
  defp plugged(hits, refused, question, base, master, sites) do
    case ModuleStateCompiler.event_module(Search.after_event()) do
      nil -> {hits, length(refused), []}
      _plugins -> hits |> by_site(question, base, master) |> joined(hits, refused, sites)
    end
  end

  defp by_site(hits, question, base, master) do
    for {site_id, own} <- Enum.group_by(hits, & &1.site_id) do
      on_site = Ash.Query.filter(base, site_id == ^site_id)
      {site_id, Search.plugged(own, reader(master, site_id), question, on_site, [])}
    end
  end

  defp joined(answers, hits, refused, sites) do
    failed = for {site_id, {:refused, _why, _sentence}} <- answers, do: site_id
    places = hits |> Enum.with_index() |> Map.new(fn {hit, place} -> {hit.item_id, place} end)

    kept =
      for({_site_id, {:ok, {own, _dropped, _refused}, _left_out}} <- answers, hit <- own, do: hit)
      |> Enum.sort_by(&Map.get(places, &1.item_id, length(hits)))

    {kept, length(refused) + max(length(hits) - length(kept), 0),
     Enum.filter(sites, &(&1.id in failed))}
  end

  ## What is said

  defp unsearched([]), do: []

  defp unsearched(sites) do
    [
      plain(
        "default",
        gettext_noop("Not searched here: {$sites}. Pick the site to search it alone."),
        sites: names(sites)
      )
    ]
  end

  # Once one model was asked, the sites it did not answer for: those with notes and no vectors of it.
  defp words_only(groups, sites, master) do
    asked =
      for %{spaces: spaces, vector: {:ok, _vector}} <- groups, %{site_id: id} <- spaces, do: id

    whys = for %{vector: {:error, why}} <- groups, uniq: true, do: why

    case asked == [] and whys == [] do
      true -> []
      false -> asked |> holding(sites, master) |> by_words_alone(whys)
    end
  end

  defp by_words_alone([], _whys), do: []

  defp by_words_alone(sites, whys) do
    [
      plain("default", gettext_noop("Searched by words alone: {$sites}."), sites: names(sites))
      | whys
    ]
  end

  # The `sites` with something to find and not in `asked`, in one read.
  defp holding(asked, sites, master) do
    KnowledgeItem
    |> Scope.reading(master, nil)
    |> Ash.Query.filter(state == :fresh and site_id not in ^asked)
    |> sites_of(sites)
  end

  # The sites with a memory in a store a plugin added: one read, none while no plugin adds one.
  defp stored(sites, master) do
    case Enum.map(MemorySystem.stores(), &Plugins.key/1) do
      [] ->
        []

      keys ->
        KnowledgeMemory
        |> Scope.reading(master, nil)
        |> Ash.Query.filter(system in ^keys)
        |> sites_of(sites)
        |> stored_said()
    end
  end

  defp stored_said([]), do: []

  defp stored_said(sites) do
    [
      plain(
        "default",
        gettext_noop(
          "Memories kept in a store of a plugin are searched with their site picked: {$sites}."
        ),
        sites: names(sites)
      )
    ]
  end

  defp sites_of(query, sites) do
    ids =
      query
      |> Ash.Query.distinct(:site_id)
      |> Ash.Query.select([:id, :site_id])
      |> Ash.read!(page: false)
      |> MapSet.new(& &1.site_id)

    Enum.filter(sites, &MapSet.member?(ids, &1.id))
  end

  defp names(sites) do
    named = sites |> Enum.take(@named) |> Enum.map_join(", ", & &1.name)

    case length(sites) - @named do
      more when more > 0 -> gettext("{$sites} and {$more} more", sites: named, more: more)
      _all -> named
    end
  end

  # The master on one site, for what a plugin or a source is handed. No read.
  defp reader(master, site_id),
    do: %Reader{actor: master, site_id: site_id, caller: :page, tags: Reader.tags(master)}
end
