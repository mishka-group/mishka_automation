# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideNotes.Knowledge.Articles do
  @moduledoc """
  The articles as a linked source: Knowledge indexes what `:published` reads as the system (a
  draft never) and answers a hit only when the same read, as the reader, still answers it.
  """

  use MishkaAutomation.Knowledge.Source,
    key: "outside_notes.articles",
    label: "Outside notes",
    summary: "Published articles, read only.",
    mode: :linked,
    resource: OutsideNotes.Article,
    read: :published,
    title: :title,
    text: [:body],
    format: :markdown

  @impl true
  def url(article, _site_id), do: "/notes/" <> article.slug

  @impl true
  def reach(%{private: true, author_id: author_id}), do: ["user:#{author_id}"]
  def reach(_article), do: ["public"]
end

defmodule OutsideNotes.Knowledge.Keep do
  @moduledoc """
  A capturing source: keeps one article, found by its slug, as a note of its own. The note is
  then the truth; a later edit of the article does not change it.
  """

  use MishkaAutomation.Knowledge.Source,
    key: "outside_notes.keep",
    label: "Keep an article",
    summary: "Keeps one article as a note, by its slug.",
    mode: :capture,
    kind: :article,
    inputs: [:slug]

  require Ash.Query

  @impl true
  def check(%{slug: slug}) when is_binary(slug) and slug != "", do: :ok
  def check(_input), do: {:error, "Name the article's slug."}

  @impl true
  def fetch(%{slug: slug}, %{actor: actor, site_id: site_id}) do
    OutsideNotes.Article
    |> Ash.Query.for_read(:published, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(slug == ^slug)
    |> Ash.read_one()
    |> case do
      {:ok, %{title: title, body: body}} -> {:ok, %{title: title, text: body, format: :markdown}}
      {:ok, nil} -> {:error, "No article you may read has that slug."}
      {:error, _error} -> {:error, "The articles could not be read."}
    end
  end
end

defmodule OutsideNotes.Knowledge.Embedder do
  @moduledoc """
  An embedder that needs no service: a text's words hashed into 64 numbers, so two texts that
  share words are close. It runs in the server's own process, as a local model would.
  """

  use MishkaAutomation.Knowledge.Embedder,
    key: "outside_notes.hashed",
    label: "Hashed words",
    summary: "Embeds a text by its words, hashed into 64 numbers, on this server."

  @dimensions 64

  @impl true
  def models(_context) do
    [
      %{
        id: "hashed-64",
        label: "Hashed words, 64",
        dimensions: @dimensions,
        max_batch: 32,
        max_tokens: 512,
        price: 0.0
      }
    ]
  end

  @impl true
  def embed(texts, %{model: "hashed-64"}, _context) do
    words = Enum.map(texts, &OutsideNotes.words/1)
    tokens = Enum.sum_by(words, &length/1)

    {:ok, %{vectors: Enum.map(words, &vector/1), tokens: tokens, cost: 0}}
  end

  def embed(_texts, %{model: model}, _context), do: {:error, "There is no model #{model}."}

  defp vector(words) do
    counts = Enum.frequencies_by(words, &:erlang.phash2(&1, @dimensions))

    0..(@dimensions - 1)
    |> Enum.map(&:erlang.float(Map.get(counts, &1, 0)))
    |> normal()
  end

  defp normal(numbers) do
    numbers
    |> Enum.sum_by(&(&1 * &1))
    |> :math.sqrt()
    |> normal(numbers)
  end

  defp normal(+0.0, [_first | rest]), do: [1.0 | rest]
  defp normal(length, numbers), do: Enum.map(numbers, &(&1 / length))
end

defmodule OutsideNotes.Knowledge.Reranker do
  @moduledoc """
  A reranker that needs no service: the hits that share the most words with the question come
  first, the rest keep their order.
  """

  use MishkaAutomation.Knowledge.Reranker,
    key: "outside_notes.overlap",
    label: "Shared words",
    summary: "Puts first the hits that share the most words with the question."

  @impl true
  def models(_context), do: [%{id: "overlap", label: "Shared words"}]

  @impl true
  def rerank(question, documents, %{model: "overlap"}, _context) do
    asked = question |> OutsideNotes.words() |> MapSet.new()

    ranked =
      documents
      |> Enum.with_index()
      |> Enum.map(fn {document, index} -> %{index: index, score: shared(document, asked)} end)
      |> Enum.sort_by(& &1.score, :desc)

    {:ok, ranked}
  end

  def rerank(_question, _documents, %{model: model}, _context),
    do: {:error, "There is no model #{model}."}

  defp shared(document, asked) do
    document
    |> OutsideNotes.words()
    |> Enum.count(&MapSet.member?(asked, &1))
  end
end

defmodule OutsideNotes.Knowledge.Sources do
  @moduledoc "Adds the articles and the capture of one article to Knowledge's sources."
  use MishkaInstaller.Event.Hook, event: "knowledge:sources", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data) do
    mine = [OutsideNotes.Knowledge.Articles, OutsideNotes.Knowledge.Keep]
    {:reply, %{data | modules: modules ++ mine}}
  end
end

defmodule OutsideNotes.Knowledge.Embedders do
  @moduledoc "Adds the hashed-words embedder to the models a site may embed with."
  use MishkaInstaller.Event.Hook, event: "knowledge:embedders", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.Embedder]}}
end

defmodule OutsideNotes.Knowledge.Rerankers do
  @moduledoc "Adds the shared-words reranker to the rerankers a site may pick."
  use MishkaInstaller.Event.Hook, event: "knowledge:rerankers", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.Reranker]}}
end

defmodule OutsideNotes.Knowledge.EvalCases do
  @moduledoc """
  The questions the articles must answer, shipped to every site's Knowledge suite: a person may
  hold one back, never change it.
  """
  use MishkaInstaller.Event.Hook, event: "knowledge:eval:cases", initial: %{priority: 50}

  @impl true
  def call(%{cases: cases} = data) do
    mine = [
      %{
        name: "outside_notes: refund time",
        question: "how long do refunds take",
        expect: [%{slug: "refunds"}],
        source: "outside_notes.articles"
      }
    ]

    {:reply, %{data | cases: cases ++ mine}}
  end
end

defmodule OutsideNotes.Knowledge.OrgParser do
  @moduledoc """
  A parser of Org files (`text/org`): `*` headings at their depth, `-` list items, and the rest
  paragraphs.
  """

  use MishkaAutomation.Knowledge.Parser,
    key: "outside_notes.org",
    label: "Org files",
    summary: "Reads an Org file's headings, lists and paragraphs.",
    media_types: ["text/org"]

  @impl true
  def parse(binary, _options) do
    case String.valid?(binary) do
      true -> {:ok, %{title: nil, language: nil, blocks: blocks(binary)}}
      false -> {:error, "The file is not text in UTF-8."}
    end
  end

  defp blocks(text) do
    text
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.chunk_by(&String.starts_with?(&1, "- "))
    |> Enum.flat_map(&block/1)
  end

  defp block(["- " <> _item | _rest] = items),
    do: [%{type: :list, items: Enum.map(items, &String.trim_leading(&1, "- "))}]

  defp block(lines), do: Enum.map(lines, &line/1)

  defp line("*" <> _rest = line) do
    {stars, heading} = line |> String.split(" ", parts: 2) |> List.to_tuple()
    %{type: :heading, level: min(String.length(stars), 6), text: heading}
  end

  defp line(line), do: %{type: :paragraph, text: line}
end

defmodule OutsideNotes.Knowledge.BySection do
  @moduledoc """
  A cut rule: one piece a section under its heading path, cut into more where a section is
  over the memory's `max` tokens, counted as Knowledge counts them
  (`MishkaAutomation.Knowledge.Tokens`).
  """

  use MishkaAutomation.Knowledge.Chunker,
    key: "outside_notes.by_section",
    label: "One piece a section",
    summary: "Keeps each section as one piece, cut where it is too long."

  alias MishkaAutomation.Knowledge.Tokens

  @impl true
  def chunk(blocks, settings) do
    blocks
    |> Enum.reduce({[], []}, &section/2)
    |> elem(1)
    |> Enum.reverse()
    |> Enum.flat_map(fn {path, words} -> pieces(path, Enum.reverse(words), settings.max) end)
  end

  defp section(%{type: :heading, level: level, text: text}, {path, sections}) do
    path = Enum.take(path, level - 1) ++ [text]
    {path, [{path, []} | sections]}
  end

  defp section(block, {path, [{path, words} | sections]}),
    do: {path, [{path, Enum.reverse(block_words(block), words)} | sections]}

  defp section(block, {path, sections}),
    do: {path, [{path, Enum.reverse(block_words(block))} | sections]}

  defp block_words(%{type: :list, items: items}), do: Enum.flat_map(items, &Tokens.words/1)

  defp block_words(%{type: :table, header: header, rows: rows}),
    do:
      Enum.flat_map([header || [] | rows], &Enum.flat_map(&1, fn cell -> Tokens.words(cell) end))

  defp block_words(%{text: text}), do: Tokens.words(text)

  defp pieces(_path, [], _max), do: []

  defp pieces(path, words, max) do
    words
    |> Enum.chunk_while("", &fill(&1, &2, max), &rest/1)
    |> Enum.map(&%{text: &1, heading_path: path})
  end

  defp fill(word, "", _max), do: {:cont, word}

  defp fill(word, text, max) do
    longer = text <> " " <> word

    case Tokens.estimate(longer) <= max do
      true -> {:cont, longer}
      false -> {:cont, text, word}
    end
  end

  defp rest(""), do: {:cont, ""}
  defp rest(text), do: {:cont, text, ""}
end

defmodule OutsideNotes.Knowledge.Glossary do
  @moduledoc "An enricher: tags an item with the shop's glossary words its text uses."

  use MishkaAutomation.Knowledge.Enricher,
    key: "outside_notes.glossary",
    label: "Glossary words",
    summary: "Tags a text with the shop's glossary words it uses."

  @glossary MapSet.new(~w(refund refunds invoice shipping parcel))

  @impl true
  def enrich(facts, pieces, _context) do
    found =
      pieces
      |> Enum.flat_map(&OutsideNotes.words(&1.text))
      |> Enum.filter(&MapSet.member?(@glossary, &1))

    %{facts | tags: Enum.uniq(facts.tags ++ found)}
  end
end

defmodule OutsideNotes.Knowledge.Titles do
  @moduledoc """
  A search arm: the pieces whose title holds the question's longest word, read through the
  reader's filter.
  """

  use MishkaAutomation.Knowledge.Retriever,
    key: "outside_notes.titles",
    label: "Titles",
    summary: "Finds the pieces whose title holds the question's longest word."

  require Ash.Query

  @impl true
  def retrieve(_base, %{terms: []}, _options), do: {:ok, %{pieces: [], looked_in: nil}}

  def retrieve(base, %{terms: terms}, %{limit: limit}) do
    pattern = "%" <> Enum.max_by(terms, &String.length/1) <> "%"

    base
    |> Ash.Query.filter(ilike(title, ^pattern))
    |> Ash.Query.limit(limit)
    |> Ash.read()
    |> case do
      {:ok, pieces} -> {:ok, %{pieces: pieces, looked_in: nil}}
      {:error, error} -> {:error, error}
    end
  end
end

defmodule OutsideNotes.Knowledge.Parsers do
  @moduledoc "Adds the Org parser to Knowledge's index, on `\"knowledge:parsers\"`."
  use MishkaInstaller.Event.Hook, event: "knowledge:parsers", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.OrgParser]}}
end

defmodule OutsideNotes.Knowledge.NoPriceTable do
  @moduledoc "A cleaner: a captured page's table of prices that ended is left out."
  use MishkaAutomation.Knowledge.Cleaner,
    key: "outside_notes.no_price_table",
    label: "Old price tables",
    summary: "Leaves out a table of prices that ended."

  @impl true
  def clean(blocks, _context) do
    {ended, kept} = Enum.split_with(blocks, &ended?/1)
    {:ok, kept, Enum.map(ended, &%{block: &1, why: "a price table that ended"})}
  end

  defp ended?(%{type: :table, header: header}) when is_list(header), do: "Ended" in header
  defp ended?(_block), do: false
end

defmodule OutsideNotes.Knowledge.Cleaners do
  @moduledoc "Adds the cleaner of old price tables to Knowledge's capture, on `\"knowledge:cleaners\"`."
  use MishkaInstaller.Event.Hook, event: "knowledge:cleaners", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.NoPriceTable]}}
end

defmodule OutsideNotes.Knowledge.Chunkers do
  @moduledoc "Adds the cut by section to Knowledge's index, on `\"knowledge:chunkers\"`."
  use MishkaInstaller.Event.Hook, event: "knowledge:chunkers", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.BySection]}}
end

defmodule OutsideNotes.Knowledge.Enrichers do
  @moduledoc "Adds the glossary tags to Knowledge's index, on `\"knowledge:enrichers\"`."
  use MishkaInstaller.Event.Hook, event: "knowledge:enrichers", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.Glossary]}}
end

defmodule OutsideNotes.Knowledge.Retrievers do
  @moduledoc "Adds the titles arm to search, on `\"knowledge:retrievers\"`."
  use MishkaInstaller.Event.Hook, event: "knowledge:retrievers", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideNotes.Knowledge.Titles]}}
end
