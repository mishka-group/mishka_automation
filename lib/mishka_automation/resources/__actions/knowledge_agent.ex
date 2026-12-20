# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.KnowledgeAgent do
  @moduledoc """
  The body of `MishkaAutomation.Knowledge.Agent`'s two actions, one `:step` each: `:search`
  (`:read_hits`) and `:ask` (`:read_answer`). Each makes the reader from the call's actor and
  tenant (`MishkaAutomation.Knowledge.Reader.new/2`, `caller: :hub` for a call through the MCP
  hub, `:page` otherwise) and runs the one door of search, so its filter, its log, its plugins
  and its span are the ones the page and a step go through. The answer is plain data for an
  agent (`shown/1`), each citation with the note's address on the admin.
  """
  use Ash.Resource.Actions.Implementation

  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.Reader
  alias MishkaAutomationWeb.Routes

  @impl true
  def run(input, opts, context) do
    args = input.arguments
    search = [limit: args.limit, memories: args[:memory_ids]]

    with {:ok, reader} <-
           Reader.new(context.actor, site_id: context.tenant, caller: caller(input.context)) do
      opts[:step] |> asked(args.query, reader, search) |> shown()
    end
  end

  defp asked(:search, query, reader, search), do: Knowledge.search(query, reader, search)
  defp asked(:ask, query, reader, search), do: Knowledge.ask(query, reader, search)

  defp caller(%{shared: %{hub: %{}}}), do: :hub
  defp caller(_context), do: :page

  @doc """
  What an agent reads of a search or an ask: the hits (or the numbered sources) with each
  citation's `note` as the note's address on the admin, nil for a linked record.
  """
  @spec shown({:ok, map()} | {:error, String.t()}) :: {:ok, map()} | {:error, String.t()}
  def shown({:ok, %{hits: hits} = found}),
    do:
      {:ok,
       %{
         mode: found.mode,
         looked_in: found.looked_in,
         hits: Enum.map(hits, &hit/1)
       }}

  def shown({:ok, %{sources: sources} = answered}),
    do:
      {:ok,
       %{
         mode: answered.mode,
         looked_in: answered.looked_in,
         answer: answered.answer,
         sources: Enum.map(sources, &%{&1 | cite: cite(&1.cite)})
       }}

  def shown({:error, _sentence} = refused), do: refused

  defp hit(hit),
    do: %{
      title: hit.title,
      source: hit.source,
      scope: hit.scope,
      score: hit.score,
      share: hit.share,
      passages: hit.passages,
      cite: cite(hit.cite)
    }

  defp cite(cite),
    do: %{
      note: cite.note_id && Routes.knowledge_note_path(cite.note_id),
      note_id: cite.note_id,
      address: cite.address,
      title: cite.title,
      version: cite.version,
      piece: cite.piece,
      passage: cite.passage
    }
end
