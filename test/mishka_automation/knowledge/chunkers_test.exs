# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ChunkersTest do
  @moduledoc """
  The core chunkers (`MishkaAutomation.Knowledge.Chunker`, #231): `structure` cuts at headings,
  then paragraphs, then sentences, never above 512 tokens, keeps each section's heading path and
  never cuts a table row or a line of code; and the pieces of any text, joined without their
  overlap, give the text back.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  import MishkaAutomation.Test.Case, only: [watch_telemetry: 1]

  alias MishkaAutomation.Knowledge.{Chunker, Tokens}
  alias MishkaAutomation.Knowledge.Chunker.{Fixed, Settings, Structure}

  @settings Settings.new()

  defp cut(blocks, settings \\ @settings), do: Chunker.pieces(Structure, blocks, settings)

  defp sentences(count),
    do:
      Enum.map_join(
        1..count,
        " ",
        &"Sentence #{&1} says how long a refund takes to reach the buyer."
      )

  test "a heading starts a section and every piece of it keeps the heading path above it" do
    pieces =
      cut([
        %{type: :heading, level: 1, text: "Billing"},
        %{type: :paragraph, text: "Invoices go out on the first day."},
        %{type: :heading, level: 2, text: "Refunds"},
        %{type: :paragraph, text: "Refunds take 14 days."},
        %{type: :heading, level: 3, text: "Late ones"},
        %{type: :paragraph, text: "A late one is paid by hand."},
        %{type: :heading, level: 2, text: "Taxes"},
        %{type: :paragraph, text: "Taxes are on the invoice."}
      ])

    assert Enum.map(pieces, &{&1.heading_path, &1.text}) == [
             {["Billing"], "Invoices go out on the first day."},
             {["Billing", "Refunds"], "Refunds take 14 days."},
             {["Billing", "Refunds", "Late ones"], "A late one is paid by hand."},
             {["Billing", "Taxes"], "Taxes are on the invoice."}
           ]
  end

  test "short paragraphs of a section share a piece up to the target" do
    assert [%{text: "One.\n\nTwo.\n\nThree.", tokens: 5}] =
             cut([
               %{type: :paragraph, text: "One."},
               %{type: :paragraph, text: "Two."},
               %{type: :paragraph, text: "Three."}
             ])
  end

  test "a long paragraph is cut at its sentences, its pieces near the target and never above 512" do
    pieces = cut([%{type: :paragraph, text: sentences(200)}])

    assert length(pieces) > 5
    assert Enum.all?(pieces, &(&1.tokens <= 512))
    assert Enum.all?(Enum.drop(pieces, -1), &(&1.tokens > 200 and &1.tokens <= 300))
    assert Enum.all?(pieces, &(&1.text =~ ~r/\.\z/))
    assert [0 | overlaps] = Enum.map(pieces, & &1.overlap)
    assert Enum.all?(overlaps, &(&1 > 0))
  end

  test "a sentence over 512 tokens is cut at its words" do
    word_soup = Enum.map_join(1..1_000, " ", &"w#{&1}")
    pieces = cut([%{type: :paragraph, text: word_soup}])

    assert Enum.all?(pieces, &(&1.tokens <= 512))
    assert pieces |> Enum.flat_map(&Tokens.words(own(&1))) == Tokens.words(word_soup)
  end

  test "a table is its own piece: every piece starts with the header and no row is cut" do
    rows = for n <- 1..150, do: ["Plan #{n}", "#{n * 10} a month", "Seats for #{n} people"]

    pieces =
      cut([
        %{type: :paragraph, text: sentences(2)},
        %{type: :table, header: ["Plan", "Price", "Seats"], rows: rows}
      ])

    [intro | tables] = pieces
    assert intro.text == sentences(2)
    assert [_, _ | _] = tables
    assert Enum.all?(tables, &String.starts_with?(&1.text, "Plan | Price | Seats\n"))
    assert Enum.all?(tables, &(&1.tokens <= 512 and &1.overlap == 0))

    kept = tables |> Enum.flat_map(&(&1.text |> String.split("\n") |> tl()))
    assert kept == Enum.map(rows, &Enum.join(&1, " | "))
  end

  test "a code block is its own piece of whole lines" do
    lines = for n <- 1..400, do: "IO.puts(\"line #{n} of the script\")"
    pieces = cut([%{type: :code, text: Enum.join(lines, "\n"), language: "elixir"}])

    assert [_, _ | _] = pieces
    assert Enum.all?(pieces, &(&1.tokens <= 512))
    assert Enum.flat_map(pieces, &String.split(&1.text, "\n")) == lines
  end

  test "smaller settings cut smaller pieces, and the fixed chunker cuts by size with no heading" do
    small = Settings.new(%{target: 60, overlap: 5, max: 80})
    assert Enum.all?(cut([%{type: :paragraph, text: sentences(50)}], small), &(&1.tokens <= 80))

    fixed =
      Chunker.pieces(
        Fixed,
        [%{type: :heading, level: 1, text: "A"}, %{type: :paragraph, text: sentences(80)}],
        @settings
      )

    assert [_, _ | _] = fixed
    assert Enum.all?(fixed, &(&1.heading_path == [] and &1.tokens <= 512))
  end

  describe "a piece that says nothing alone" do
    @since "(since 1.15.0)"

    test "joins the text under its heading, in front of code and after it" do
      code = %{type: :code, text: sentences(3), language: nil}
      heading = %{type: :heading, level: 2, text: "chunk_every/2"}
      long = %{type: :paragraph, text: sentences(3)}

      for blocks <- [
            [heading, %{type: :paragraph, text: @since}, code],
            [heading, code, %{type: :paragraph, text: @since}],
            [heading, long, code, %{type: :paragraph, text: @since}]
          ] do
        pieces = cut(blocks)
        assert Enum.all?(pieces, &(&1.tokens >= @settings.least))
        assert Enum.any?(pieces, &(&1.text =~ @since and &1.text =~ "Sentence 1"))
        assert Enum.all?(pieces, &(&1.heading_path == ["chunk_every/2"]))
      end
    end

    test "never goes under another heading" do
      assert [%{heading_path: ["Enum"]}, %{heading_path: ["Enum", "Since"], text: @since}] =
               cut([
                 %{type: :heading, level: 1, text: "Enum"},
                 %{type: :paragraph, text: sentences(2)},
                 %{type: :heading, level: 2, text: "Since"},
                 %{type: :paragraph, text: @since}
               ])
    end

    test "stays alone where nothing stands beside it, and where a site asks for no smallest size" do
      assert [%{text: @since}] = cut([%{type: :paragraph, text: @since}])

      blocks = [
        %{type: :paragraph, text: @since},
        %{type: :code, text: sentences(3), language: nil}
      ]

      assert [%{text: @since}, _code] = cut(blocks, Settings.new(%{least: 0}))
    end
  end

  test "settings out of range are the defaults" do
    assert Settings.new(%{target: 1}) == Settings.new()
  end

  test "a chunker's piece of an unknown shape or over max tokens is dropped and told" do
    defmodule Broken do
      @moduledoc false
      def chunk(_blocks, _settings),
        do: [
          %{text: "kept", heading_path: []},
          %{body: "no text"},
          %{text: String.duplicate("w ", 900), heading_path: []}
        ]
    end

    ref = watch_telemetry([MishkaAutomation.Knowledge.Parser.dropped_event()])

    assert [%{text: "kept", tokens: 2, overlap: 0}] = Chunker.pieces(Broken, [], @settings)
    assert_received {_event, ^ref, %{count: 1}, %{what: :piece}}
    assert_received {_event, ^ref, %{count: 1}, %{what: :piece}}
  end

  defp own(piece), do: String.slice(piece.text, piece.overlap..-1//1)

  defp block do
    words = StreamData.string(:alphanumeric, min_length: 1, max_length: 12)

    StreamData.one_of([
      StreamData.map(
        StreamData.list_of(words, min_length: 1, max_length: 400),
        &%{type: :paragraph, text: Enum.join(&1, " ") <> "."}
      ),
      StreamData.map(
        StreamData.list_of(words, min_length: 1, max_length: 20),
        &%{type: :list, items: &1}
      )
    ])
  end

  property "the pieces of a section, joined without their overlap, give its text back" do
    check all(blocks <- StreamData.list_of(block(), min_length: 1, max_length: 6), max_runs: 50) do
      pieces = cut(blocks)

      words =
        Enum.flat_map(blocks, fn
          %{type: :paragraph, text: text} -> Tokens.words(text)
          %{type: :list, items: items} -> Enum.flat_map(items, &["-" | Tokens.words(&1)])
        end)

      assert pieces |> Enum.flat_map(&Tokens.words(own(&1))) == words
      assert Enum.all?(pieces, &(&1.tokens <= 512))
    end
  end

  property "the fixed chunker's pieces, joined without their overlap, give the words back" do
    check all(
            words <-
              StreamData.list_of(StreamData.string(:alphanumeric, min_length: 1, max_length: 12),
                min_length: 1,
                max_length: 1_500
              ),
            max_runs: 50
          ) do
      pieces =
        Chunker.pieces(Fixed, [%{type: :paragraph, text: Enum.join(words, " ")}], @settings)

      assert pieces |> Enum.flat_map(&Tokens.words(own(&1))) == words
    end
  end
end

defmodule MishkaAutomation.Knowledge.ChunkersTest.Structure do
  use MishkaAutomation.Test.KnowledgeChunkerCase,
    async: true,
    module: MishkaAutomation.Knowledge.Chunker.Structure
end

defmodule MishkaAutomation.Knowledge.ChunkersTest.Fixed do
  use MishkaAutomation.Test.KnowledgeChunkerCase,
    async: true,
    module: MishkaAutomation.Knowledge.Chunker.Fixed
end
