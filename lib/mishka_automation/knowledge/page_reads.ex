# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.PageReads do
  @moduledoc """
  What the Knowledge page (#233) reads for its blocks, one function a block, each as the person
  who looks (the resources' own policies), on one site or, for a master with `site_id` nil, over every
  site (`MishkaAutomation.Scope.reading/3`), in as many queries whatever the number of sites:

    * `numbers/2`: the five numbers, the Scopes rings' counts and Read by runs today's count
      (`MishkaAutomation.Knowledge.Numbers`); four queries;
    * `kinds/3`: the notes of each kind for the filters of the address, and the memory picked (its
      name, its system, the pages of a linked one); one query, two with a memory;
    * `trail/2`: Nothing is overwritten, the newest note that replaced another and the notes it
      replaced, newest first; one read of the note with two levels of what it replaced loaded;
    * `find/3`: Find by meaning's search (`MishkaAutomation.Knowledge.search/3`, caller `:page`),
      timed; over every site, `MishkaAutomation.Knowledge.Search.Everywhere`.

  The page runs each off its first paint (`MishkaCmsCoreWeb.Live.Admin.Panel.read/3`).
  """

  require Ash.Query

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.{Numbers, Reader, Systems}
  alias MishkaAutomation.Knowledge.Search.Everywhere
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, Scope}

  @doc "The page's numbers: `%{notes:, pieces:, searches:, reads:}`."
  @spec numbers(map(), String.t() | nil) :: {:ok, map()}
  def numbers(actor, site_id),
    do:
      {:ok,
       %{
         notes: Numbers.notes(actor, site_id),
         pieces: Numbers.pieces(actor, site_id),
         searches: Numbers.searches(actor, site_id),
         reads: Numbers.reads(actor, site_id)
       }}

  @doc """
  The notes of each kind for `filters` (`"mem"`, `"scope"`, `"by"`), keyed by the kind words and
  `"all"`, with `:memory_name`, the name of the memory `"mem"` names when the person may read it,
  and `:memory`, that memory's `name`, its `system` (`MishkaAutomation.Knowledge.Systems.get/1`)
  and the `pages` a memory of a linked system searches where they are.
  """
  @spec kinds(map(), String.t() | nil, map()) :: {:ok, map()}
  def kinds(actor, site_id, filters) do
    counts = Numbers.kinds(actor, site_id, filters)
    memory = memory(actor, site_id, filters["mem"])
    {:ok, Map.merge(counts, %{memory_name: memory && memory.name, memory: memory})}
  end

  defp memory(actor, site_id, id) when is_binary(id) and id != "" do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} ->
        KnowledgeMemory
        |> Scope.reading(actor, site_id)
        |> Ash.Query.filter(id == ^uuid)
        |> Ash.Query.select([:id, :site_id, :name, :system, :tidy, :tidied])
        |> Ash.Query.load(:pages_count)
        |> Ash.read_one()
        |> case do
          {:ok, %{} = memory} ->
            %{
              name: memory.name,
              site_id: memory.site_id,
              system: Systems.get(memory.system),
              pages: memory.pages_count,
              tidy: memory.tidy,
              tidied: memory.tidied
            }

          _none ->
            nil
        end

      :error ->
        nil
    end
  end

  defp memory(_actor, _site_id, _id), do: nil

  @doc """
  The trail of Nothing is overwritten: the newest note `actor` may read that replaced another,
  then the one it replaced and the one before that; `[]` while no note replaced another.
  """
  @spec trail(map(), String.t() | nil) :: {:ok, [KnowledgeNote.t()]}
  def trail(actor, site_id) do
    shown = [:id, :site_id, :title, :state, :inserted_at, :old_at, :old_reason, :replaces_id]

    KnowledgeNote
    |> Scope.reading(actor, site_id)
    |> Ash.Query.filter(not is_nil(replaces_id))
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select(shown)
    |> Ash.Query.load([
      :added_by_text,
      replaces: [:added_by_text, replaces: [:added_by_text]]
    ])
    |> Ash.read_one()
    |> case do
      {:ok, nil} -> {:ok, []}
      {:ok, note} -> {:ok, chain(note, [])}
      {:error, error} -> {:error, error}
    end
  end

  defp chain(%KnowledgeNote{replaces: %KnowledgeNote{} = older} = note, kept),
    do: chain(older, [note | kept])

  defp chain(%KnowledgeNote{} = note, kept), do: Enum.reverse([note | kept])

  @doc """
  Searches `question` for Find by meaning as `actor` on `site_id`: the search's result with `ms`,
  how long it took, or `%{hits: [], refused: sentence}` when search said no.
  """
  @spec find(map(), String.t() | nil, String.t()) :: {:ok, map()}
  def find(actor, site_id, question) do
    started = System.monotonic_time()

    case searched(actor, site_id, question) do
      {:ok, result} ->
        ms = System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)
        {:ok, Map.put(result, :ms, ms)}

      {:error, sentence} when is_binary(sentence) ->
        {:ok, %{hits: [], refused: sentence}}
    end
  end

  defp searched(actor, nil, question), do: Everywhere.run(question, actor, limit: 8)

  defp searched(actor, site_id, question) do
    with {:ok, reader} <- Reader.new(actor, site_id: site_id, caller: :page),
         do: Knowledge.search(question, reader, limit: 8)
  end
end
