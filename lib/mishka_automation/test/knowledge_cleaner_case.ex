# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeCleanerCase do
  @moduledoc """
  The contract of a Knowledge cleaner (`MishkaAutomation.Knowledge.Cleaner`) as one `use` line in
  a developer's own suite:

      defmodule MyShop.NoPriceTableTest do
        use MishkaAutomation.Test.KnowledgeCleanerCase,
          module: MyShop.Knowledge.NoPriceTable,
          goes: [%{type: :table, header: ["Price", "Until"], rows: [["9", "2020-01-01"]]}],
          stays: [%{type: :table, header: ["Price"], rows: [["9"]]}]
      end

  It cleans a spread of texts (the ones a chunker is checked with, a page with its frame, nothing at all) and checks that
  each block left out has a reason, that no word is lost without one, that a code block and a table stay as they are, that
  cleaning twice is cleaning once, and that it reads no database. Of `goes` every block is left out, and of `stays` every
  one stays.
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.fetch!(opts, :module)

    quote do
      @cleaner unquote(module)

      test "#{inspect(@cleaner)} names itself" do
        info = @cleaner.info()
        assert is_binary(info.key) and is_binary(info.label) and is_binary(info.summary)
      end

      test "#{inspect(@cleaner)} cleans every text by the contract" do
        unquote(__MODULE__).check!(@cleaner)
      end

      test "#{inspect(@cleaner)} leaves out its own and nothing else" do
        unquote(__MODULE__).check!(
          @cleaner,
          unquote(opts[:goes] || []),
          unquote(opts[:stays] || []),
          unquote(opts[:context] || Macro.escape(%{}))
        )
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.Knowledge.{Cleaner, Tokens}
  alias MishkaAutomation.Test.KnowledgeChunkerCase

  @context %{
    source: "link",
    media_type: "text/html",
    title: "Refunds",
    language: "en",
    address: nil,
    frame: MapSet.new()
  }

  @doc false
  def check!(cleaner) do
    {_cleaned, queries} =
      MishkaAutomation.Test.Case.queries(fn ->
        for {name, blocks} <- texts(), do: check_text!(cleaner, name, blocks)
      end)

    assert queries == [], "a cleaner looks at the blocks alone and reads no database"
  end

  @doc false
  def check!(cleaner, goes, stays, context) do
    context = Map.merge(@context, context)

    for block <- goes do
      assert %{blocks: [], left_out: [%{block: ^block}], failed: []} =
               Cleaner.run([block], context, [cleaner]),
             "#{inspect(cleaner)} kept #{inspect(block)}"
    end

    for block <- stays do
      assert %{blocks: [^block], left_out: [], failed: []} =
               Cleaner.run([block], context, [cleaner]),
             "#{inspect(cleaner)} did not keep #{inspect(block)}"
    end
  end

  defp texts do
    KnowledgeChunkerCase.texts() ++
      [
        {"a page with its frame",
         [
           %{type: :paragraph, text: "Skip to content"},
           %{type: :heading, level: 1, text: "Refunds"},
           %{type: :paragraph, text: "Refunds take 14 days."},
           %{type: :paragraph, text: "Refunds take 14 days."},
           %{type: :code, language: "elixir", text: "# Copyright 2026\nIO.puts(:ok)"},
           %{type: :paragraph, text: "© 2026 The shop"}
         ]}
      ]
  end

  defp check_text!(cleaner, name, blocks) do
    assert {:ok, _kept, _left_out} = cleaner.clean(blocks, @context)
    cleaned = Cleaner.run(blocks, @context, [cleaner])

    assert cleaned.failed == [], "#{inspect(cleaner)} answered #{name} against the contract"
    again = Cleaner.run(cleaned.blocks, @context, [cleaner])

    assert {again.blocks, again.left_out} == {cleaned.blocks, []},
           "#{inspect(cleaner)} finds more in #{name} the second time"

    there = words(cleaned.blocks ++ Enum.map(cleaned.left_out, & &1.block))

    for word <- words(blocks),
        do:
          assert(
            MapSet.member?(there, word),
            "#{inspect(cleaner)} lost #{inspect(word)} of #{name} without a reason"
          )
  end

  defp words(blocks), do: blocks |> Enum.flat_map(&block_words/1) |> MapSet.new()
  defp block_words(%{type: :list, items: items}), do: Enum.flat_map(items, &Tokens.words/1)

  defp block_words(%{type: :table, header: header, rows: rows}),
    do: [header || [] | rows] |> List.flatten() |> Enum.flat_map(&Tokens.words/1)

  defp block_words(%{text: text}), do: Tokens.words(text)
end
