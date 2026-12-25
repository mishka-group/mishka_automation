# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeRetrieverCase do
  @moduledoc """
  The contract of a search arm (`MishkaAutomation.Knowledge.Retriever`) as one `use` line in a
  developer's own suite:

      defmodule MyExtension.TitlesTest do
        use MishkaAutomation.Test.KnowledgeRetrieverCase, module: MyExtension.Knowledge.Titles
      end

  It writes the same words into notes of two sites and of two scopes (a site's note and one
  person's own), indexes them, and asks the retriever as a reader of the first site who is not
  the owner of the personal note: every piece it answers must be one of the pieces that reader
  may read (read through the base query alone, with no question), at most `limit`, never a piece
  of the other site or of the other person; and a question with no word answers nothing or
  only readable pieces too. It needs the database: the case starts the sandbox and the site
  (`MishkaAutomation.Test.Case.automation_site/1`) itself.
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.fetch!(opts, :module)

    quote do
      @retriever unquote(module)

      test "#{inspect(@retriever)} names itself" do
        info = @retriever.info()
        assert is_binary(info.key) and is_binary(info.label) and is_binary(info.summary)
      end

      test "#{inspect(@retriever)} answers only pieces its reader may read", ctx do
        unquote(__MODULE__).check!(@retriever, ctx)
      end
    end
  end

  setup tags do
    MishkaAutomation.Test.Case.setup_sandbox(tags)
    :ok
  end

  setup {MishkaAutomation.Test.Case, :automation_site}

  import ExUnit.Assertions
  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge.{Question, Reader, Retriever, Search}

  @words "Refund policy: refunds take fourteen days and the desk signs each refund."

  @doc false
  def check!(retriever, %{site: site, admin: admin}) do
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(site.id)
    note!(memory, title: "Refunds", text: @words, actor: admin)

    owner = reader(site, permissions: ["admin:dashboard:automation:knowledge:write"])
    note!(nil, title: "My refunds", text: @words, actor: owner)

    other = MishkaCmsCore.Test.Factory.create_site!()
    {:ok, other_memory} = MishkaAutomation.Knowledge.site_memory(other.id)
    note!(other_memory, title: "Their refunds", text: @words)
    index!(site)

    {:ok, reader} = Reader.new(reader(site), [])
    base = Search.base(reader, %{memory_ids: reader.memory_ids, widest: :site})
    allowed = base |> Ash.read!() |> MapSet.new(& &1.id)
    assert MapSet.size(allowed) == 1, "the reader should read only the site note's piece"

    if Retriever.ready?(retriever, site.id) do
      for text <- ["refund fourteen days", "how long does a refund take", "   "],
          do: asked!(retriever, base, reader, allowed, text)
    end
  end

  defp asked!(retriever, base, reader, allowed, text) do
    assert {:ok, %{pieces: pieces}} =
             retriever.retrieve(base, Question.new(text), %{limit: 5, reader: reader})

    assert Enum.drop(pieces, 5) == [], "#{inspect(retriever)} answered more than its limit"

    assert Enum.all?(pieces, &MapSet.member?(allowed, &1.id)),
           "#{inspect(retriever)} answered a piece its reader may not read"
  end
end
