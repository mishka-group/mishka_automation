# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge do
  @moduledoc """
  Knowledge: memories of notes that people, agents and workflows read and write, each as its
  memory and scope allow (`docs/knowledge.md`, ADR 0037, plan #228).

  The rows:

    * `MishkaAutomation.KnowledgeMemory`: a shelf of notes, shared with the site, of one
      project, or one person's;
    * `MishkaAutomation.KnowledgeNote`: one note, with its scope inside the memory and its life
      (fresh, waiting for a person, old, archived);
    * `MishkaAutomation.KnowledgeNoteVersion`: every version of a note's text;
    * `MishkaAutomation.KnowledgeItem` and `MishkaAutomation.KnowledgePiece`: what is indexed and
      the pieces search finds (`MishkaAutomation.Knowledge.Index`);
    * `MishkaAutomation.KnowledgeSearch`, `MishkaAutomation.KnowledgeRead` and
      `MishkaAutomation.KnowledgeNoteDay`: the searches, what each run step read, and each
      note's finds per day.

  Who reads what is one rule, in the resources themselves
  (`MishkaAutomation.Resources.Checks.KnowledgeReach`). Where another extension takes part:
  `MishkaAutomation.Knowledge.BeforeSave` (`"knowledge:note:before_save"`), the index's parsers,
  chunkers and enrichers and its two events (`MishkaAutomation.Knowledge.Index`), and search's
  retrievers and two events (`MishkaAutomation.Knowledge.Search`).

  The functions here are the three memories every site has, each made once, and search.
  """

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Knowledge.{Reader, Search}

  alias MishkaAutomation.{KnowledgeMemory, Project}

  require Ash.Query
  require Logger

  @doc """
  The Site memory of `site_id`, made the first time it is asked for: Automation's install asks
  (`MishkaAutomation.Provision`). A second call answers the same row. It is the system's own
  write: `KnowledgeMemory :provision` refuses every person.
  """
  @spec site_memory(String.t()) :: {:ok, KnowledgeMemory.t()} | {:error, term()}
  def site_memory(site_id) do
    KnowledgeMemory
    |> Ash.Changeset.for_create(:provision, %{}, tenant: site_id, authorize?: false)
    |> Ash.create()
    |> logged(site_id)
  end

  @doc """
  Makes what `site_id` lacks of the memories every site has: its Site memory and the memory of
  each of its projects. A site set up, or a project made, before Knowledge (#230) has none;
  Automation's install (`MishkaAutomation.Provision`) and the installer's `knowledge` seed part
  (`MishkaAutomation.Hooks.Seed`) call this, so such a site gets them. Two reads, then one write
  for each memory missing; a second call writes nothing. Answers how many it made.
  """
  @spec ensure_memories(String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def ensure_memories(site_id) do
    with {:ok, _site_memory} <- site_memory(site_id) do
      kept =
        KnowledgeMemory
        |> Ash.Query.filter(origin == :project)
        |> Ash.Query.select([:project_id])
        |> Ash.read!(tenant: site_id, authorize?: false)
        |> MapSet.new(& &1.project_id)

      Project
      |> Ash.Query.select([:id, :name])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.reject(&MapSet.member?(kept, &1.id))
      |> Enum.reduce_while({:ok, 0}, &project_memory(&1, &2, site_id))
    end
  end

  defp project_memory(project, {:ok, made}, site_id) do
    KnowledgeMemory
    |> Ash.Changeset.for_create(:for_project, %{project_id: project.id, name: project.name},
      tenant: site_id,
      authorize?: false
    )
    |> Ash.create()
    |> case do
      {:ok, _memory} -> {:cont, {:ok, made + 1}}
      {:error, error} -> {:halt, logged({:error, error}, site_id)}
    end
  end

  @doc """
  The notebook of `actor` on their site (or on `site_id`, for a master), made the first time
  they keep a note of their own. A second call answers the same row.
  """
  @spec notebook(map(), String.t() | nil) :: {:ok, KnowledgeMemory.t()} | {:error, term()}
  def notebook(actor, site_id \\ nil) do
    KnowledgeMemory
    |> Ash.Changeset.for_create(:notebook, %{}, actor: actor, tenant: site_id || actor.site_id)
    |> Ash.create()
  end

  defp logged({:ok, _memory} = done, _site_id), do: done

  defp logged({:error, error} = failed, site_id) do
    Logger.warning(
      "[mishka_automation] the Site memory of #{site_id} was not made: #{Raised.kinds(error)}"
    )

    failed
  end

  @doc """
  Searches `question` as `reader` (a `MishkaAutomation.Knowledge.Reader`, or a person, read
  into one on their own site): the hits, best first, each with its citation, never a piece the
  reader may not read, and with no AI key. See `MishkaAutomation.Knowledge.Search` for the
  options (`:limit`, `:widest`, `:memories`) and what it answers.

      {:ok, reader} = MishkaAutomation.Knowledge.Reader.new(person)
      {:ok, result} = MishkaAutomation.Knowledge.search("how long does a refund take", reader, limit: 8)
      result.mode       #=> :words
      hd(result.hits)   #=> %{title: "Refund policy", cite: %{note_id: "…", version: 2, piece: 1, passage: "…"}, ...}
  """
  @spec search(String.t(), Reader.t() | map(), keyword()) ::
          {:ok, Search.result()} | {:error, String.t()}
  def search(question, reader, opts \\ [])
  def search(question, %Reader{} = reader, opts), do: Search.run(question, reader, opts)

  def search(question, actor, opts) do
    with {:ok, reader} <- Reader.new(actor, Keyword.take(opts, [:site_id, :caller])),
         do: Search.run(question, reader, opts)
  end

  @doc """
  Asks `question` as `reader`: the same search as `search/3`, with the same options and rules,
  answered as numbered `sources`, the best passage of each hit with its citation, best first.
  It asks no model, so `answer` is nil: its caller writes the answer from the sources, each sentence
  naming its source's `n`. In a workflow the step "Answer from notes" writes it from what a Search
  Knowledge step found (`ai.answer`), so its cost counts for the run; on the hub the
  agent that asked writes it. `MishkaAutomation.Knowledge.Answer` checks a written answer's numbers.

      {:ok, asked} = MishkaAutomation.Knowledge.ask("how long does a refund take", reader, limit: 3)
      asked.answer        #=> nil
      hd(asked.sources)   #=> %{n: 1, title: "Refund policy", passage: "…", cite: %{note_id: "…", version: 2, ...}}
  """
  @spec ask(String.t(), Reader.t() | map(), keyword()) :: {:ok, map()} | {:error, String.t()}
  def ask(question, reader, opts \\ []) do
    with {:ok, found} <- search(question, reader, opts) do
      sources =
        found.hits
        |> Enum.with_index(1)
        |> Enum.map(fn {hit, n} ->
          %{
            n: n,
            title: hit.title,
            scope: hit.scope,
            passage: hit.cite.passage,
            from_outside: hit.from_outside,
            cite: hit.cite
          }
        end)

      {:ok,
       %{
         mode: found.mode,
         said: found.said,
         looked_in: found.looked_in,
         answer: nil,
         sources: sources,
         search_id: found.search_id
       }}
    end
  end
end
