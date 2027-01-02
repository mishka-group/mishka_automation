# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Cleaner do
  @moduledoc """
  What leaves out of a captured text the blocks that say nothing (`docs/knowledge.md`, "Cleaning"), between the parser and
  the chunker, with no model. The core's, in this order: `broken` (wrong letters, lines cut in two, the same block twice),
  `frame_words` ("Skip to content"), `every_page` (what stands on most pages of one source) and `licence`. An extension adds
  its own on `"knowledge:cleaners"` (`MishkaAutomation.Plugins`):

      defmodule MyShop.Knowledge.NoPriceTable do
        use MishkaAutomation.Knowledge.Cleaner,
          key: "my_shop.no_price_table",
          label: "Old price tables",
          summary: "Leaves out a table of prices that ended."

        @impl true
        def clean(blocks, _context) do
          {dropped, kept} = Enum.split_with(blocks, &MyShop.Prices.ended?/1)
          {:ok, kept, Enum.map(dropped, &%{block: &1, why: "a price table that ended"})}
        end
      end

  `clean/2` is handed the blocks (`t:MishkaAutomation.Knowledge.Parser.block/0`) and a context: `source` (the capturing
  source's key), `media_type`, `title`, `language`, `address` and `frame`, the words of what stands on most pages of the
  source (`frame/1`). It answers the blocks that stay, in their order, and each one it left out with the reason a person reads, in English (`gettext_noop/1` lets it be translated where it is shown). A
  cleaner never changes what is inside a code block or a table, and does the same to its own answer: nothing. A cleaner that
  answers something else, or stops with an error, leaves the text as it was and is named in `failed`.
  The test kit is `MishkaAutomation.Test.KnowledgeCleanerCase`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Knowledge.Parser
  alias MishkaAutomation.Plugins

  @most_pages 4
  @rounds 5

  @typedoc """
  A block left out: its text as Markdown writes it, the reason, the cleaner's key, and how many blocks of the cleaned text
  stand before its place.
  """
  @type left_out :: %{
          block: Parser.block(),
          why: String.t(),
          by: String.t(),
          at: non_neg_integer()
        }

  @typedoc "One that an earlier cleaning left out, as the note keeps it (`MishkaAutomation.Knowledge.LeftOut.seed/1`)."
  @type seeded :: %{kept: map(), at: non_neg_integer()}

  @typedoc "What is left of a text, what was left out of it, and the labels of the cleaners that failed."
  @type cleaned :: %{
          blocks: [Parser.block()],
          left_out: [left_out() | seeded()],
          failed: [String.t()]
        }

  guardedstruct do
    callback :clean,
             [blocks :: [Parser.block()], context :: map()],
             {:ok, [Parser.block()], [%{block: Parser.block(), why: String.t()}]},
             doc: "Answers the blocks that stay, in order, and each one left out with its reason."
  end

  @doc "`blocks` after every installed cleaner, each handed what the one before it kept."
  @spec run([Parser.block()], map()) :: cleaned()
  def run(blocks, context \\ %{}),
    do: run(blocks, context, Plugins.all(:knowledge_cleaners))

  @doc """
  `blocks` after `cleaners`, in their order, and once more while they still find something: what stands beside a block that
  went may only now be said twice.
  """
  @spec run([Parser.block()], map(), [module()]) :: cleaned()
  def run(blocks, context, cleaners), do: run(blocks, context, cleaners, [])

  @doc "As `run/3`, for a text that was cleaned before: `left_out` are the ones from then, which keep their places (`MishkaAutomation.Knowledge.LeftOut.seed/1`)."
  @spec run([Parser.block()], map(), [module()], [seeded()]) :: cleaned()
  def run(blocks, context, cleaners, left_out),
    do: round(%{blocks: blocks, left_out: left_out, failed: []}, context, cleaners, @rounds)

  defp round(so_far, _context, _cleaners, 0), do: so_far

  defp round(%{blocks: blocks} = so_far, context, cleaners, rounds) do
    case Enum.reduce(cleaners, so_far, &cleaned(&1, context, &2)) do
      %{blocks: ^blocks} = cleaned -> cleaned
      cleaned -> round(cleaned, context, cleaners, rounds - 1)
    end
  end

  defp cleaned(cleaner, context, %{blocks: before} = so_far) do
    with {:ok, kept, dropped} <- answer(cleaner, before, context),
         true <- kept?(kept, before) and Enum.all?(dropped, &reasoned?/1) do
      places = places(before, kept)

      own =
        Enum.map(dropped, &Map.merge(&1, %{by: cleaner.info().key, at: index(before, &1.block)}))

      left_out =
        Enum.map(so_far.left_out ++ own, &%{&1 | at: Enum.count(places, fn at -> at < &1.at end)})

      %{so_far | blocks: kept, left_out: left_out}
    else
      _failed ->
        Parser.dropped(cleaner, :clean)
        %{so_far | failed: Enum.uniq(so_far.failed ++ [cleaner.info().label])}
    end
  end

  # An extension's cleaner runs while a person waits for their note, so its error costs its own work and not the note.
  defp answer(cleaner, blocks, context) do
    cleaner.clean(blocks, context)
  rescue
    error -> {:raised, error}
  end

  # The blocks that stay are of a known shape, and a code block or a table among them is one that was there.
  defp kept?(kept, before) when is_list(kept) do
    whole =
      for %{type: type} = block when type in [:code, :table] <- before,
          into: MapSet.new(),
          do: block

    length(Parser.blocks(kept, __MODULE__)) == length(kept) and
      Enum.all?(kept, &(&1.type not in [:code, :table] or MapSet.member?(whole, &1)))
  end

  defp kept?(_kept, _before), do: false

  defp reasoned?(%{block: %{type: _type}, why: why}) when is_binary(why),
    do: String.trim(why) != ""

  defp reasoned?(_dropped), do: false

  # Where each kept block stood before. One that a cleaner changed stands where the next one of `before` does.
  defp places(before, kept) do
    {places, _rest} =
      Enum.map_reduce(kept, Enum.with_index(before), fn block, rest ->
        case Enum.drop_while(rest, &(elem(&1, 0) != block)) do
          [{_block, at} | rest] -> {at, rest}
          [] -> {rest |> List.first({nil, length(before)}) |> elem(1), rest}
        end
      end)

    places
  end

  defp index(blocks, block), do: Enum.find_index(blocks, &(&1 == block)) || length(blocks)

  @doc """
  What stands on most of `pages`, each page's blocks as a list, as the words of those blocks (`words/1`): the frame of a
  site, whatever it says and in whatever language. Nothing for fewer than #{@most_pages} pages, where what stands on most of
  them may be their subject. A heading is never frame: many pages of one site are built with the same ones.

      iex> menu = %{type: :paragraph, text: "Ask us anything"}
      iex> pages = for n <- 1..4, do: [menu, %{type: :paragraph, text: "Page \#{n}"}]
      iex> MishkaAutomation.Knowledge.Cleaner.frame(pages)
      MapSet.new(["Ask us anything"])
      iex> pages |> Enum.take(3) |> MishkaAutomation.Knowledge.Cleaner.frame()
      MapSet.new([])
  """
  @spec frame([[Parser.block()]]) :: MapSet.t(String.t())
  def frame(pages),
    do: pages |> Enum.map(&{:one, &1}) |> frames() |> Map.get(:one, MapSet.new())

  @doc "The `frame/1` of each site, from pairs of a site and a page's blocks in any order, read once. Pages of no site (nil) have none."
  @spec frames(Enumerable.t({site, [Parser.block()]})) :: %{site => MapSet.t(String.t())}
        when site: term()
  def frames(pages) do
    for {site, {count, words}} <- Enum.reduce(pages, %{}, &stands/2),
        count >= @most_pages,
        into: %{},
        do: {site, for({words, on} <- words, on > count / 2, into: MapSet.new(), do: words)}
  end

  defp stands({nil, _blocks}, sites), do: sites

  defp stands({site, blocks}, sites) do
    {count, words} = Map.get(sites, site, {0, %{}})

    words =
      for(%{type: type} = block when type != :heading <- blocks, do: words(block))
      |> Enum.uniq()
      |> Enum.reduce(words, &Map.update(&2, &1, 1, fn on -> on + 1 end))

    Map.put(sites, site, {count + 1, words})
  end

  @doc ~s(The words of one block, whatever its kind: the items of a list and the cells of a table with " | " between them.)
  @spec words(Parser.block()) :: String.t()
  def words(%{type: :list, items: items}), do: Enum.join(items, " | ")

  def words(%{type: :table, header: header, rows: rows}),
    do: [header || [] | rows] |> List.flatten() |> Enum.join(" | ")

  def words(%{text: text}), do: text
end
