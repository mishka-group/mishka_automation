# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeChunkerCase do
  @moduledoc """
  The contract of a Knowledge chunker (`MishkaAutomation.Knowledge.Chunker`) as one `use` line in
  a developer's own suite:

      defmodule MyExtension.ByPageTest do
        use MishkaAutomation.Test.KnowledgeChunkerCase, module: MyExtension.Knowledge.ByPage
      end

  It cuts a spread of texts (headings over short and long paragraphs, a list, a table of many
  rows, a long code block, a text in Arabic letters, nothing at all) with the default settings
  and with small ones, and checks every piece: of the shape `%{text, heading_path}`, never empty,
  never over `max` tokens, with an `overlap` no longer than its text; that no piece is dropped
  (`MishkaAutomation.Knowledge.Chunker.pieces/3` keeps them all); that every word of the text is
  in some piece; and that it reads no database, since the index job runs it in its transaction.
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.fetch!(opts, :module)

    quote do
      @chunker unquote(module)

      test "#{inspect(@chunker)} names itself" do
        info = @chunker.info()
        assert is_binary(info.key) and is_binary(info.label) and is_binary(info.summary)
      end

      test "#{inspect(@chunker)} cuts every text into pieces that keep the contract" do
        unquote(__MODULE__).check!(@chunker)
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.Knowledge.{Chunker, Tokens}

  @doc "A spread of parsed texts a chunker is checked with: `{name, blocks}`."
  @spec texts() :: [{String.t(), [map()]}]
  def texts do
    long =
      Enum.map_join(1..120, " ", &"Sentence #{&1} says what refunds take and who signs them.")

    [
      {"empty", []},
      {"one paragraph", [%{type: :paragraph, text: "Refunds take 14 days."}]},
      {"headings",
       [
         %{type: :heading, level: 1, text: "Billing"},
         %{type: :paragraph, text: "Invoices go out on the first day."},
         %{type: :heading, level: 2, text: "Refunds"},
         %{type: :paragraph, text: long},
         %{type: :list, items: ["Ask the desk.", "Wait for the mail."]}
       ]},
      {"a table",
       [
         %{
           type: :table,
           header: ["Plan", "Price", "Seats"],
           rows: for(n <- 1..200, do: ["Plan #{n}", "#{n * 10}", "#{n}"])
         }
       ]},
      {"code",
       [%{type: :code, language: "elixir", text: Enum.map_join(1..300, "\n", &"IO.puts(#{&1})")}]},
      {"arabic",
       [%{type: :paragraph, text: String.duplicate("سياسة الاسترداد أربعة عشر يوما. ", 200)}]}
    ]
  end

  @doc false
  def check!(chunker) do
    settings = [
      Chunker.Settings.new(),
      Chunker.Settings.new(%{target: 80, overlap: 10, max: 120})
    ]

    {_cut, queries} =
      MishkaAutomation.Test.Case.queries(fn ->
        for sizes <- settings,
            {name, blocks} <- texts(),
            do: check_text!(chunker, name, blocks, sizes)
      end)

    assert queries == [],
           "a chunker runs inside the index job's transaction and reads no database"
  end

  defp check_text!(chunker, name, blocks, sizes) do
    answered = chunker.chunk(blocks, sizes)
    assert is_list(answered), "#{inspect(chunker)} answered no list for #{name}"

    pieces = Chunker.pieces(chunker, blocks, sizes)

    assert length(pieces) == length(answered),
           "#{inspect(chunker)} answered a piece that is dropped for #{name}"

    for piece <- pieces do
      assert String.trim(piece.text) != ""

      assert piece.tokens <= sizes.max,
             "a piece of #{name} is #{piece.tokens} tokens, over #{sizes.max}"

      assert Enum.all?(piece.heading_path, &is_binary/1)
      assert piece.overlap <= String.length(piece.text)
    end

    cut = MapSet.new(Enum.flat_map(pieces, &Tokens.words(&1.text)))

    for word <- blocks |> Enum.flat_map(&words/1) |> Enum.uniq() do
      assert MapSet.member?(cut, word), "#{inspect(chunker)} lost #{inspect(word)} of #{name}"
    end
  end

  defp words(%{type: :heading}), do: []
  defp words(%{type: :list, items: items}), do: Enum.flat_map(items, &Tokens.words/1)

  defp words(%{type: :table, header: header, rows: rows}),
    do:
      Enum.flat_map([header || [] | rows], &Enum.flat_map(&1, fn cell -> Tokens.words(cell) end))

  defp words(%{text: text}), do: Tokens.words(text)
end
