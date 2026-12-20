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

  alias MishkaAutomation.Knowledge.{Reader, Search}

  alias MishkaAutomation.KnowledgeMemory

  require Logger

  @doc """
  The Site memory of `site_id`, made the first time it is asked for: Automation's install asks
  (`MishkaAutomation.Provision`). A second call answers the same row.
  """
  @spec site_memory(String.t()) :: {:ok, KnowledgeMemory.t()} | {:error, term()}
  def site_memory(site_id) do
    KnowledgeMemory
    |> Ash.Changeset.for_create(:provision, %{}, tenant: site_id)
    |> Ash.create()
    |> logged(site_id)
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
      "[mishka_automation] the Site memory of #{site_id} was not made: #{Exception.message(Ash.Error.to_error_class(error))}"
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
end
