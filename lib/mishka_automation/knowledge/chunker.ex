# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Chunker do
  @moduledoc """
  What cuts a parsed text's blocks into pieces (`docs/knowledge.md`, "Chunking"). The core's are
  `structure` (the default: headings, then paragraphs, then sentences) and `fixed` (by size
  only); an extension adds its own on `"knowledge:chunkers"` (`MishkaAutomation.Plugins`):

      defmodule MyExtension.Knowledge.ByPage do
        use MishkaAutomation.Knowledge.Chunker,
          key: "my_extension.by_page",
          label: "One piece a page",
          summary: "Keeps each page of a scanned book as one piece."

        @impl true
        def chunk(blocks, _settings),
          do: for(%{type: :paragraph, text: text} <- blocks, do: %{text: text, heading_path: []})
      end

  `chunk/2` is handed the blocks (`MishkaAutomation.Knowledge.Parser`) and the memory's settings
  (`MishkaAutomation.Knowledge.Chunker.Settings`: `target`, `overlap`, `least` and `max` tokens) and
  answers the pieces in order, each `%{text:, heading_path: [heading]}` and, when it repeats the
  end of the one before, `overlap:` (how many characters at its start do). A piece of another
  shape, or over `max` tokens, is dropped and told (`pieces/2`). It is pure: no database, no
  service. The test kit is `MishkaAutomation.Test.KnowledgeChunkerCase`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Knowledge.{Parser, Tokens}

  @typedoc "One piece a chunker answers."
  @type piece :: %{
          required(:text) => String.t(),
          required(:heading_path) => [String.t()],
          optional(:overlap) => non_neg_integer()
        }

  guardedstruct do
    callback :chunk, [blocks :: [Parser.block()], settings :: map()], [piece()],
      doc: "Cuts `blocks` into pieces, in order."
  end

  @doc """
  The pieces `chunker` cuts `blocks` into with `settings`, each with its `tokens` and its
  `overlap` (0 when it repeats nothing); a piece of an unknown shape, or over `max` tokens, is
  dropped and told on `[:mishka_cms, :automation_knowledge, :plugin, :dropped]`.
  """
  @spec pieces(module(), [Parser.block()], map()) :: [map()]
  def pieces(chunker, blocks, settings) do
    chunker.chunk(blocks, settings)
    |> List.wrap()
    |> Enum.flat_map(&piece(&1, chunker, settings))
  end

  defp piece(%{text: text, heading_path: path} = piece, chunker, settings)
       when is_binary(text) and is_list(path) do
    tokens = Tokens.estimate(text)

    cond do
      String.trim(text) == "" ->
        []

      tokens > settings.max or not Enum.all?(path, &is_binary/1) ->
        Parser.dropped(chunker, :piece)

      true ->
        [%{text: text, heading_path: path, tokens: tokens, overlap: overlap(piece, text)}]
    end
  end

  defp piece(_other, chunker, _settings), do: Parser.dropped(chunker, :piece)

  defp overlap(%{overlap: overlap}, text) when is_integer(overlap) and overlap >= 0,
    do: min(overlap, String.length(text))

  defp overlap(_piece, _text), do: 0

  @doc """
  The chunker a memory uses: `structure` unless the memory names another that is installed.
  """
  @spec for_key(String.t() | nil) :: module()
  def for_key(key) do
    case MishkaAutomation.Plugins.fetch(:knowledge_chunkers, key || "structure") do
      {:ok, chunker} -> chunker
      :error -> MishkaAutomation.Knowledge.Chunker.Structure
    end
  end
end

defmodule MishkaAutomation.Knowledge.Chunker.Settings do
  @moduledoc """
  How big a chunker's pieces are, in estimated tokens (`MishkaAutomation.Knowledge.Tokens`):
  `target` 300, `overlap` 30 between neighbours of one section, never above `max` 512; a piece under `least` 15 (about 60
  letters) says too little alone and joins a neighbour, 0 leaves each as it is. The
  defaults follow Chroma's chunking study (200 to 400 tokens, little overlap) and the Knowledge
  board ("pieces of about 300 tokens with a little overlap").
  """

  use GuardedStruct

  guardedstruct do
    field :target, integer(), default: 300, derives: "validate(integer, min_len=50, max_len=2000)"
    field :overlap, integer(), default: 30, derives: "validate(integer, min_len=0, max_len=200)"
    field :least, integer(), default: 15, derives: "validate(integer, min_len=0, max_len=200)"
    field :max, integer(), default: 512, derives: "validate(integer, min_len=64, max_len=4000)"
  end

  @doc "The defaults, or `attrs` over them; a value out of range is the default's."
  @spec new(map()) :: t()
  def new(attrs \\ %{}) do
    case builder(attrs) do
      {:ok, settings} -> settings
      {:error, _errors} -> elem(builder(%{}), 1)
    end
  end
end
