# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SearchPluginsTest do
  @moduledoc """
  Search's plugin points (#232): a retriever an extension adds is fused with `words` and reads
  through the reader's filter; a plugin on `"knowledge:search:before"` rewrites, narrows or
  refuses a question, and one that raises leaves the search as it was; a plugin on
  `"knowledge:search:after"` drops a hit, and a hit it adds is read again as the reader.
  """

  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.{Knowledge, KnowledgePiece}

  @moduletag :capture_log

  defmodule Titles do
    @moduledoc false
    use MishkaAutomation.Knowledge.Retriever,
      key: "test.titles",
      label: "Titles",
      summary: "Finds the pieces whose title holds the question."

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

  defmodule TitlesToo do
    @moduledoc false
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [Titles]}}
  end

  defmodule Rewrite do
    @moduledoc false
    def call(%{question: "refuse me"} = data),
      do: {:reply, %{data | refuse: "Ask the desk instead."}}

    def call(%{question: "money back"} = data),
      do: {:reply, %{data | question: "refund", options: %{data.options | limit: 1}}}

    def call(data), do: {:reply, data}
  end

  defmodule Broken do
    @moduledoc false
    def call(_data), do: raise("broken plugin")
  end

  defmodule DropAndAdd do
    @moduledoc false
    def call(%{hits: hits} = data) do
      added = Process.get(:added_piece)
      kept = Enum.reject(hits, &(&1.title == "Dropped"))
      {:reply, %{data | hits: kept ++ [%{title: "Added", cite: %{piece_id: added}}]}}
    end
  end

  setup :automation_site

  setup %{site: site, admin: admin} do
    {:ok, memory} = Knowledge.site_memory(site.id)

    %{
      memory: memory,
      note: note!(memory, title: "Refunds", text: "Refunds take fourteen days.", actor: admin)
    }
  end

  test "a retriever an extension adds is fused with words", ctx do
    plug_in(:knowledge_retrievers, TitlesToo)

    note!(ctx.memory,
      title: "Refund desk",
      text: "The desk is on the second floor.",
      actor: ctx.admin
    )

    index!(ctx.site)

    result = search(ctx.admin, "Refund")
    assert result.mode == :hybrid
    assert result.arms == ["words", "test.titles"]
    assert [%{share: %{words: words}} | _rest] = result.hits
    assert words > 0 and words < 1
    refute_leaks(result, ctx.admin)
  end

  test "before: a plugin rewrites and narrows a question, or refuses it with a sentence", ctx do
    plug_in(MishkaAutomation.Events.knowledge_search_before(), Rewrite)
    index!(ctx.site)

    ctx.admin |> search("money back") |> assert_found(ctx.note)
    assert {:error, "Ask the desk instead."} = Knowledge.search("refuse me", ctx.admin)
  end

  test "before: a plugin that raises leaves the search as it was", ctx do
    plug_in(MishkaAutomation.Events.knowledge_search_before(), Broken)
    index!(ctx.site)

    ctx.admin |> search("refunds") |> assert_found(ctx.note)
  end

  test "after: a plugin drops a hit, and a hit it adds is kept only when the reader may read it",
       ctx do
    plug_in(MishkaAutomation.Events.knowledge_search_after(), DropAndAdd)
    note!(ctx.memory, title: "Dropped", text: "Refunds of gifts are dropped.", actor: ctx.admin)
    owner = reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:write"])
    note!(nil, title: "Theirs", text: "My own notes.", actor: owner)
    index!(ctx.site)

    [theirs] =
      KnowledgePiece
      |> Ash.Query.filter(title == "Theirs")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    Process.put(:added_piece, theirs.id)

    result = search(ctx.admin, "refunds")
    assert Enum.map(result.hits, & &1.title) == ["Refunds"]
    assert result.dropped == 2

    [refunds] =
      KnowledgePiece
      |> Ash.Query.filter(title == "Refunds")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    Process.put(:added_piece, refunds.id)
    assert ["Added"] = Enum.map(search(ctx.admin, "gifts").hits, & &1.title)
  end
end
