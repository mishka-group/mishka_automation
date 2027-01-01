# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser do
  @moduledoc """
  What reads a source's bytes into blocks a chunker can cut on structure (`docs/knowledge.md`,
  "Parsing"). The core's are `text`, `markdown`, `html` and `csv`; an extension adds its own on
  `"knowledge:parsers"` (`MishkaAutomation.Plugins`), keyed by the media types it reads:

      defmodule MyExtension.Knowledge.OrgParser do
        use MishkaAutomation.Knowledge.Parser,
          key: "my_extension.org",
          label: "Org files",
          summary: "Reads an Org file's headings and text.",
          media_types: ["text/org"]

        @impl true
        def parse(binary, _options),
          do: {:ok, %{title: nil, language: nil, blocks: MyExtension.Org.blocks(binary)}}
      end

  `parse/2` answers `{:ok, %{title:, language:, blocks:}}` or `{:error, sentence}`, the sentence
  a person reads on the failed item. A parser of recordings adds `seconds:`, how long it was; one of pages may add `date:`,
  the day the page says it is of (a `Date`), and `linked:`, the share of its words that stand in a link (0.0 to 1.0). The
  options hold `most_bytes`, how large a web page its site reads
  (`MishkaAutomation.Settings.SiteLimits.page_bytes/1`); for a recording Capture hands over the file's
  `media_type`, its `name`, the `site_id` and `who` it is for (`t:MishkaAutomation.AI.OnProvider.who/0`).
  A block is one of:

    * `%{type: :heading, level: 1..6, text: text}`;
    * `%{type: :paragraph, text: text}`;
    * `%{type: :list, items: [text]}`;
    * `%{type: :table, header: [text] | nil, rows: [[text]]}`;
    * `%{type: :code, text: text, language: text | nil}`.

  A parser that needs a tool on the server (the core's `pdf` runs `pdftotext`) may say whether it
  can run with `ready/0`: `:ok`, or `{:error, sentence}` naming what to install. Settings,
  Knowledge lists every parser and shows that sentence for one that is not ready (`unready/0`).

  `takes/1` says the same of one file from its type and size alone, for a site, so Capture refuses a
  new file before it is stored in the media library (`takes/3`).

  A parser that works with a model of the site's own providers (the AI part's `recording`) says
  which it can use with `offers/1` and `model/2`, as an embedder does
  (`MishkaAutomation.Knowledge.Embedder`); the one that reads `audio/mpeg` is what "Model for voice
  notes" in Settings, Knowledge sets up (`MishkaAutomation.Knowledge.VoiceModel`).

  A block of another shape is dropped and told (`[:mishka_cms, :automation_knowledge, :plugin,
  :dropped]`, `blocks/2`). The test kit is `MishkaAutomation.Test.KnowledgeParserCase`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins

  @typedoc "One block of a parsed text."
  @type block :: %{required(:type) => atom(), optional(atom()) => term()}

  @typedoc "What a parser answers."
  @type parsed :: %{
          required(:title) => String.t() | nil,
          required(:language) => String.t() | nil,
          required(:blocks) => [block()],
          optional(:seconds) => pos_integer() | nil,
          optional(:date) => Date.t() | nil,
          optional(:linked) => float()
        }

  @dropped [:mishka_cms, :automation_knowledge, :plugin, :dropped]

  guardedstruct do
    field :media_types, list(String.t()),
      enforce: true,
      derives: "validate(list, not_empty)",
      doc: "The media types it reads (`text/markdown`); the first parser of a type is used."

    callback :parse,
             [binary :: binary(), options :: map()],
             {:ok, parsed()} | {:error, String.t()},
             doc: "Reads `binary` into its title, language and blocks, or answers why it cannot."

    callback :ready, [], :ok | {:error, String.t()},
      doc:
        "Whether this server can run it: `:ok`, or the sentence a person reads in Settings, naming what to install.",
      optional: true

    callback :takes,
             [facts :: %{media_type: String.t(), size: non_neg_integer(), site_id: String.t()}],
             :ok | {:error, String.t()},
             doc:
               "Whether it can read a file of this type and size for this site now, asked before a new file is stored.",
             optional: true

    callback :offers, [site_id :: String.t()], [MishkaAutomation.Knowledge.Embedder.offer()],
      doc: "The site's model providers it can read with, and their models.",
      optional: true

    callback :model,
             [context :: map(), id :: String.t()],
             {:ok, map()} | {:error, String.t()},
             doc:
               "Finds a model by id (`id`, `label`, `price_minute`), or says why it cannot be used now.",
             optional: true
  end

  @doc """
  Every installed parser with whether this server can run it: `%{module:, label:, sentence:}`,
  `sentence` nil for one that is ready (or has no `ready/0`). No query.
  """
  @spec states() :: [%{module: module(), label: String.t(), sentence: String.t() | nil}]
  def states do
    for parser <- Plugins.all(:knowledge_parsers) do
      %{module: parser, label: parser.info().label, sentence: sentence(parser)}
    end
  end

  @doc "The installed parsers this server cannot run, as `states/0` gives them."
  @spec unready() :: [%{module: module(), label: String.t(), sentence: String.t()}]
  def unready, do: Enum.filter(states(), & &1.sentence)

  defp sentence(parser) do
    with true <- function_exported?(parser, :ready, 0),
         {:error, sentence} when is_binary(sentence) <- parser.ready() do
      sentence
    else
      _ready -> nil
    end
  end

  @doc """
  Whether a file of `media_type` and `size` bytes can be read for `site_id` now, or the sentence its
  capture would end with: what its parser says with `ready/0` and `takes/1`. No bytes are read.
  """
  @spec takes(String.t(), non_neg_integer(), String.t()) :: :ok | {:error, String.t()}
  def takes(media_type, size, site_id) do
    case {naming(media_type), media_type} do
      {nil, "audio/" <> _format} -> no_recordings()
      {nil, _read_as_text} -> :ok
      {parser, _type} -> taken(parser, %{media_type: media_type, size: size, site_id: site_id})
    end
  end

  defp taken(parser, facts) do
    case {sentence(parser), function_exported?(parser, :takes, 1)} do
      {nil, true} -> parser.takes(facts)
      {nil, false} -> :ok
      {sentence, _takes?} -> {:error, sentence}
    end
  end

  @doc "The refusal of a recording while no installed parser reads one: it is never read as a text."
  @spec no_recordings() :: {:error, String.t()}
  def no_recordings,
    do: {:error, gettext("A recording cannot be kept yet. Paste what is said in it as a text.")}

  @doc """
  The parser of `media_type` (its part before any `;`), after the kind's plugins had their say:
  the first that names it; `text` for a type no parser names.
  """
  @spec for_media_type(String.t() | nil) :: module()
  def for_media_type(media_type),
    do:
      naming(media_type) ||
        Enum.find(Plugins.all(:knowledge_parsers), &(Plugins.key(&1) == "text"))

  @doc "The first parser that names `media_type`, or nil when none does."
  @spec naming(String.t() | nil) :: module() | nil
  def naming(media_type) do
    type =
      media_type |> to_string() |> String.split(";") |> hd() |> String.trim() |> String.downcase()

    Enum.find(Plugins.all(:knowledge_parsers), &(type in Plugins.values(&1).media_types))
  end

  @doc """
  Reads `binary` with `parser` and keeps only the blocks of a known shape, each dropped one told
  on the `:plugin, :dropped` telemetry with the parser's key. A parser that answers neither
  `{:ok, map}` nor `{:error, sentence}` is a failure with a plain sentence.
  """
  @spec parse(module(), binary(), map()) :: {:ok, parsed()} | {:error, String.t()}
  def parse(parser, binary, options \\ %{}) do
    case parser.parse(binary, options) do
      {:ok, %{blocks: blocks} = parsed} when is_list(blocks) ->
        {:ok,
         %{
           title: text_or_nil(parsed[:title]),
           language: text_or_nil(parsed[:language]),
           blocks: blocks(blocks, parser),
           seconds: parsed[:seconds],
           date: date(parsed[:date]),
           linked: parsed[:linked] || 0.0
         }}

      {:error, sentence} when is_binary(sentence) ->
        {:error, sentence}

      _other ->
        dropped(parser, :answer)
        {:error, "The #{Plugins.key(parser)} parser answered something it should not."}
    end
  end

  @doc "The blocks of a known shape among `blocks`, with blank ones left out."
  @spec blocks([term()], module()) :: [block()]
  def blocks(blocks, parser) do
    Enum.flat_map(blocks, fn block ->
      case shape(block) do
        :blank -> []
        {:ok, block} -> [block]
        :error -> dropped(parser, :block)
      end
    end)
  end

  @doc """
  `entries` as blocks, with the items of its lists grouped, for a parser that walks a tree. It adds
  `:item` before what an item holds and `:item_end` after it, a list inside an item the same way. An
  item's first paragraphs are its text, and the items of a list inside it follow it in the same
  list. Anything else of an item (code, a table, a heading) is a block of its own, in its place. Two
  lists with nothing between them are one.

      iex> MishkaAutomation.Knowledge.Parser.grouped([
      ...>   :item, %{type: :paragraph, text: "Ask"}, :item,
      ...>   %{type: :paragraph, text: "the desk"}, :item_end, :item_end
      ...> ])
      [%{type: :list, items: ["Ask", "the desk"]}]
  """
  @spec grouped([block() | :item | :item_end]) :: [block()]
  def grouped(entries) do
    entries
    |> Enum.reduce({[], false}, &entry/2)
    |> elem(0)
    |> Enum.reverse()
    |> Enum.chunk_by(&is_list/1)
    |> Enum.flat_map(fn
      [texts | _items] = items when is_list(texts) -> [%{type: :list, items: items(items)}]
      blocks -> blocks
    end)
  end

  # An item is the list of its texts, in reverse, while the rest is read; `own?` is whether a
  # paragraph read now is still its text.
  defp entry(:item, {entries, _own?}), do: {[[] | entries], true}
  defp entry(:item_end, {entries, _own?}), do: {entries, false}

  defp entry(%{type: :paragraph, text: text}, {[texts | entries], true}),
    do: {[[text | texts] | entries], true}

  defp entry(block, {entries, _own?}), do: {[block | entries], false}

  defp items(items), do: for(texts <- items, do: texts |> Enum.reverse() |> Enum.join(" "))

  @doc """
  `block` as it is kept (`{:ok, block}`, its text trimmed), `:blank` when it holds no words, or
  `:error` when it is of no known shape.
  """
  @spec shape(term()) :: {:ok, block()} | :blank | :error
  def shape(%{type: :heading, level: level, text: text})
      when level in 1..6 and is_binary(text),
      do: blank_or(text, %{type: :heading, level: level, text: String.trim(text)})

  def shape(%{type: :paragraph, text: text}) when is_binary(text),
    do: blank_or(text, %{type: :paragraph, text: String.trim(text)})

  def shape(%{type: :list, items: items}) when is_list(items) do
    case for item <- items, is_binary(item), String.trim(item) != "", do: String.trim(item) do
      [] -> :blank
      items -> {:ok, %{type: :list, items: items}}
    end
  end

  def shape(%{type: :table, rows: rows} = table) when is_list(rows) do
    header = table[:header]

    case Enum.all?(rows, &cells?/1) and (is_nil(header) or cells?(header)) do
      true when rows == [] -> :blank
      true -> {:ok, %{type: :table, header: header, rows: rows}}
      false -> :error
    end
  end

  def shape(%{type: :code, text: text} = code) when is_binary(text),
    do: blank_or(text, %{type: :code, text: text, language: text_or_nil(code[:language])})

  def shape(_other), do: :error

  defp cells?(cells), do: is_list(cells) and Enum.all?(cells, &is_binary/1)

  defp blank_or(text, block), do: if(String.trim(text) == "", do: :blank, else: {:ok, block})

  defp date(%Date{} = date), do: date
  defp date(_none), do: nil

  defp text_or_nil(text) when is_binary(text) and text != "", do: text
  defp text_or_nil(_none), do: nil

  @doc "Tells that `module` of a Knowledge kind answered a shape it should not (`what`)."
  @spec dropped(module(), atom()) :: []
  def dropped(module, what) do
    :telemetry.execute(@dropped, %{count: 1}, %{module: module, what: what})
    []
  end

  @doc "The telemetry event of a module or a map that does not meet its contract."
  @spec dropped_event() :: [atom()]
  def dropped_event, do: @dropped
end
