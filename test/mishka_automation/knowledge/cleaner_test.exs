# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.CleanerTest do
  @moduledoc """
  The cleaners of Knowledge (#432): what each of the core's leaves out and what it keeps, and what a cleaner of an
  extension may do.
  """

  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false
  use ExUnitProperties

  alias MishkaAutomation.Knowledge.{Capture, Cleaner, Parser, Worth}

  doctest Cleaner

  defmodule NoPrices do
    @moduledoc false
    use Cleaner, key: "test.no_prices", label: "Old prices", summary: "Leaves out old prices."

    @impl true
    def clean(blocks, _context) do
      {dropped, kept} = Enum.split_with(blocks, &match?(%{type: :table, header: ["Price"]}, &1))
      {:ok, kept, Enum.map(dropped, &%{block: &1, why: "a price table that ended"})}
    end
  end

  defmodule Raises do
    @moduledoc false
    use Cleaner, key: "test.raises", label: "One that stops", summary: "Stops with an error."
    @impl true
    def clean(_blocks, _context), do: raise("no")
  end

  defmodule ChangesCode do
    @moduledoc false
    use Cleaner,
      key: "test.changes_code",
      label: "One that writes code",
      summary: "Changes a code block."

    @impl true
    def clean(blocks, _context), do: {:ok, Enum.map(blocks, &Map.replace(&1, :text, "other")), []}
  end

  defmodule NoReason do
    @moduledoc false
    use Cleaner,
      key: "test.no_reason",
      label: "One with no reason",
      summary: "Leaves out without a word."

    @impl true
    def clean(blocks, _context), do: {:ok, [], Enum.map(blocks, &%{block: &1, why: " "})}
  end

  defmodule Cleaners do
    @moduledoc false
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [Raises, ChangesCode, NoReason, NoPrices]}}
  end

  defp paragraph(text), do: %{type: :paragraph, text: text}
  defp heading(text), do: %{type: :heading, level: 2, text: text}
  defp page(name), do: File.read!("test/support/fixtures/knowledge/pages/#{name}.html")

  defp cleaned(name, context \\ %{}) do
    {:ok, parsed} = Parser.parse(Parser.Html, page(name))
    Cleaner.run(parsed.blocks, Map.merge(%{media_type: "text/html"}, context))
  end

  describe "a cleaner of an extension" do
    test "leaves out its own with its reason, and one that fails is named and changes nothing" do
      :ok = plug_in(:knowledge_cleaners, Cleaners)
      table = %{type: :table, header: ["Price"], rows: [["9"]]}
      code = %{type: :code, text: "IO.puts(1)", language: "elixir"}

      assert Cleaner.run([paragraph("Mugs are blue."), table, code]) == %{
               blocks: [paragraph("Mugs are blue."), code],
               left_out: [
                 %{block: table, why: "a price table that ended", by: "test.no_prices", at: 1}
               ],
               failed: ["One that stops", "One that writes code", "One with no reason"]
             }
    end
  end

  test "each left out block says how many of the kept ones stand before it" do
    blocks = [
      paragraph("Skip to content"),
      paragraph("Mugs are blue."),
      paragraph("Share"),
      paragraph("They hold tea."),
      paragraph("© 2026 The shop")
    ]

    cleaned = Cleaner.run(blocks)
    assert cleaned.blocks == [paragraph("Mugs are blue."), paragraph("They hold tea.")]

    assert Enum.map(cleaned.left_out, &{&1.block.text, &1.at}) == [
             {"Skip to content", 0},
             {"Share", 1},
             {"© 2026 The shop", 2}
           ]
  end

  property "cleaning twice is cleaning once, and no code or table is changed" do
    text =
      member_of([
        "Skip to content",
        "Mugs are blue.",
        "·",
        "â€™s mug",
        "Share",
        "© 2026 The shop",
        "a long line that is cut in the middle of a",
        "sentence",
        "Ãƒ©"
      ])

    block =
      one_of([
        map(text, &paragraph/1),
        map(text, &heading/1),
        map(list_of(text, min_length: 1, max_length: 3), &%{type: :list, items: &1}),
        map(text, &%{type: :code, text: &1, language: nil}),
        map(text, &%{type: :table, header: nil, rows: [[&1]]})
      ])

    check all(
            blocks <- list_of(block, max_length: 12),
            type <- member_of(["text/html", "application/pdf"])
          ) do
      once = Cleaner.run(blocks, %{media_type: type})
      twice = Cleaner.run(once.blocks, %{media_type: type})
      assert {twice.blocks, twice.left_out} == {once.blocks, []}

      whole = &Enum.filter(&1, fn block -> block.type in [:code, :table] end)
      assert whole.(once.blocks) -- whole.(blocks) == []
      assert Enum.all?(once.left_out, &(&1.why != "" and &1.at in 0..length(once.blocks)))
    end
  end

  describe "broken text" do
    test "is read again when it came through Windows-1252, and unseen letters go" do
      assert %{blocks: [%{text: "It’s “blue” – 5 €, café"}]} =
               Cleaner.run([paragraph("Itâ€™s â€œblueâ€\u009D â€“ 5 â‚¬, cafÃ©\u200B")])

      for text <- ["Él bebió té", "«déjà vu»", "Größe 5 €", "سياسة الاسترداد"],
          do: assert(Cleaner.run([paragraph(text)]).blocks == [paragraph(text)])
    end

    test "of a file with lines is joined where a page or a line was cut" do
      cut = [
        paragraph("The desk answers every letter within four-"),
        paragraph("teen days of its date.")
      ]

      assert [%{text: "The desk answers every letter within fourteen days of its date."}] =
               Cleaner.run(cut, %{media_type: "application/pdf"}).blocks

      assert Cleaner.run(cut, %{media_type: "text/html"}).blocks == cut
    end

    test "that says nothing or says it twice is left out with its reason" do
      cleaned =
        Cleaner.run([
          heading("Mugs"),
          paragraph("Mugs"),
          paragraph("•"),
          paragraph("Blue."),
          paragraph("Blue.")
        ])

      assert cleaned.blocks == [heading("Mugs"), paragraph("Blue.")]

      assert cleaned.left_out |> Enum.map(& &1.why) |> Enum.sort() == [
               "No words in it",
               "Said twice",
               "Said twice"
             ]
    end
  end

  # Pages written for the tests, each in the markup of a kind of site: a page of ExDoc, a post, a product, news
  # under a cookie box, one in Arabic.
  describe "a page of" do
    for {name, stays, goes} <- [
          {"docs",
           [
             "A system of plugins and events",
             "(since 0.1.0)",
             "Runs the plugins of an event",
             "# Copy link\nHook.call(\"after_login\", %{user: nil})"
           ], ["Skip to content", "Copy Markdown", "View Source", "Built using"]},
          {"blog", ["Now it takes two hours", "| 6 | 2 |"],
           ["min read", "All rights reserved", "Share on", "Subscribe", "Imprint"]},
          {"shop", ["€ 12.50", "- Height 9 cm", "within 14 days"],
           ["Add to cart", "· · ·", "•", "Share"]},
          {"news", ["since its stones moved", "From May it takes bicycles"],
           ["cookies", "Accept all", "Advertisement"]},
          {"arabic", ["يمكنك إعادة الطلب", "- احتفظ بالفاتورة"], ["تخطي", "مشاركة"]}
        ] do
      test "#{name} keeps its text and loses its frame" do
        text = unquote(name) |> cleaned() |> Map.get(:blocks) |> Capture.markdown()

        for words <- unquote(stays), do: assert(text =~ words)
        for words <- unquote(goes), do: refute(text =~ words)
      end
    end

    test "news says what it said twice once" do
      assert [_first] =
               Regex.scan(
                 ~r/two years/,
                 "news" |> cleaned() |> Map.get(:blocks) |> Capture.markdown()
               )
    end

    test "an error is not worth keeping, each of the others is" do
      assert doubt("error") == :error_page
      for name <- ~w(docs blog shop news arabic), do: assert(doubt(name) == nil)
    end

    test "a day says it, the one it changed on before the one it came out on" do
      assert parsed("blog").date == ~D[2026-12-02]
      assert parsed("news").date == ~D[2026-12-18]
      assert parsed("shop").date == nil
    end
  end

  defp parsed(name) do
    {:ok, parsed} = Parser.parse(Parser.Html, page(name))
    parsed
  end

  defp doubt(name) do
    %{title: title, linked: linked} = parsed(name)
    Worth.doubt(title, cleaned(name).blocks, linked)
  end
end

defmodule MishkaAutomation.Knowledge.Cleaner.BrokenContractTest do
  @moduledoc "The core cleaner `broken` against its contract."
  use MishkaAutomation.Test.KnowledgeCleanerCase,
    async: true,
    module: MishkaAutomation.Knowledge.Cleaner.Broken,
    goes: [%{type: :paragraph, text: "· · ·"}, %{type: :list, items: ["-", "•"]}],
    stays: [
      %{type: :paragraph, text: "5"},
      %{type: :table, header: nil, rows: [["-"]]},
      %{type: :code, text: "--", language: nil}
    ]
end

defmodule MishkaAutomation.Knowledge.Cleaner.FrameWordsContractTest do
  @moduledoc "The core cleaner `frame_words` against its contract."
  use MishkaAutomation.Test.KnowledgeCleanerCase,
    async: true,
    module: MishkaAutomation.Knowledge.Cleaner.FrameWords,
    goes: [
      %{type: :paragraph, text: "Skip to content"},
      %{type: :paragraph, text: "Copy Markdown View Source"},
      %{type: :paragraph, text: "We use cookies to make this site better. Read our policy."},
      %{type: :paragraph, text: "تخطي إلى المحتوى"},
      %{type: :list, items: ["Share on X", "Share on Facebook", "Copy link"]}
    ],
    stays: [
      %{type: :heading, level: 2, text: "Share"},
      %{type: :paragraph, text: "No"},
      %{type: :paragraph, text: "Share this page with your desk before you answer."},
      %{type: :paragraph, text: "Cookies are kept for 14 days."},
      %{type: :list, items: ["Close", "Ask the desk"]},
      %{type: :code, text: "Share", language: nil}
    ]
end

defmodule MishkaAutomation.Knowledge.Cleaner.EveryPageContractTest do
  @moduledoc "The core cleaner `every_page` against its contract."
  use MishkaAutomation.Test.KnowledgeCleanerCase,
    async: true,
    module: MishkaAutomation.Knowledge.Cleaner.EveryPage,
    context: %{frame: MapSet.new(["اسألنا"])},
    goes: [%{type: :paragraph, text: "اسألنا"}],
    stays: [%{type: :paragraph, text: "اسألنا اليوم"}]
end

defmodule MishkaAutomation.Knowledge.Cleaner.LicenceContractTest do
  @moduledoc "The core cleaner `licence` against its contract."
  use MishkaAutomation.Test.KnowledgeCleanerCase,
    async: true,
    module: MishkaAutomation.Knowledge.Cleaner.Licence,
    goes: [
      %{type: :paragraph, text: "© 2026 The shop. All rights reserved."},
      %{type: :paragraph, text: "SPDX-License-Identifier: Apache-2.0"},
      %{
        type: :code,
        text: "# SPDX-FileCopyrightText: 2026 The shop\n#\n# SPDX-License-Identifier: MIT",
        language: "elixir"
      }
    ],
    stays: [
      %{type: :paragraph, text: "Copyright protects the words of a book."},
      %{type: :paragraph, text: "The code is licensed under MIT, the pictures are not."},
      %{type: :code, text: "# Copyright 2026 The shop\nIO.puts(:ok)", language: "elixir"}
    ]
end
