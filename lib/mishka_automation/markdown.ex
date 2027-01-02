# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Markdown do
  @moduledoc """
  The one way to read Markdown here: MDEx, with either of its parsers (ADR 0101).

      config :mishka_automation, MishkaAutomation.Markdown, parser: :auto

    * `:native` is the fast one, the Rust library comrak. Its package `mdex_native` is added by the host
      (`mix mishka_automation.install`), since it does not compile on a server it has no ready-made binary for. Where it
      cannot be loaded the pure one reads;
    * `:pure` is the same written in Elixir, `mdex_pure`. It is always there, and about six times slower;
    * `:auto`, as shipped, is the native one, and the pure one where the native cannot be loaded. The server says which one
      reads as it starts (`tell/0`) while the native one is not there.

  Both answer the same tree and hold the same limits: a text of 5 MB, 5 seconds and 100 MB of memory. The native one looks
  at both limits while it reads, and the pure one reads in a process of its own that is stopped at them.
  """

  require Logger

  @most 5_000_000
  @pure "[mishka_automation] Markdown is read by the pure Elixir parser (mdex_pure), which is slower: mdex_native cannot be loaded. " <>
          "Add {:mdex_native, \"~> 0.5\"} to the dependencies, or set parser: :pure for MishkaAutomation.Markdown to keep it so."
  @options MDEx.Options.validate!(
             extension: [table: true, front_matter_delimiter: "---"],
             parse: [leave_link_reference_definitions: true],
             budget: [parse_time: 5_000, parse_memory: 100_000_000]
           )

  @typedoc "Which of MDEx's parsers reads."
  @type parser :: :auto | :native | :pure

  @doc """
  The tree of `text`, CommonMark with GitHub's tables, each node with its place in the text. An error for a text that is not
  UTF-8 or is over a limit.

      iex> {:ok, %MDEx.Document{nodes: [heading]}} = MishkaAutomation.Markdown.parse("# Mugs")
      iex> {heading.level, heading.nodes |> hd() |> Map.fetch!(:literal)}
      {1, "Mugs"}
  """
  @spec parse(String.t(), parser()) :: {:ok, MDEx.Document.t()} | {:error, :size | Exception.t()}
  def parse(text, parser \\ parser())
  def parse(text, _parser) when byte_size(text) > @most, do: {:error, :size}

  def parse(text, parser) do
    with {:ok, %{nodes: nodes, sourcepos: place}} <- module(parser).parse_document(text, @options),
         do: {:ok, %MDEx.Document{nodes: nodes, sourcepos: place}}
  end

  @doc ~S"""
  The settings a text has over it between two lines of `---`, as they are written, and the text under them; `:none` when it
  starts with none. Line ends of Windows are read as the others.

      iex> MishkaAutomation.Markdown.front("---\nname: tone\n---\n\nWrite.")
      {:ok, "name: tone", "Write."}
      iex> MishkaAutomation.Markdown.front("Write.\n\n---\n\nMore.")
      :none
  """
  @spec front(String.t()) :: {:ok, String.t(), String.t()} | :none
  def front(text) do
    text = String.replace(text, "\r\n", "\n")

    with {:ok, %{nodes: [%MDEx.FrontMatter{literal: front} | _text]}} <- parse(text),
         true <- String.starts_with?(text, front) do
      settings =
        front
        |> String.trim()
        |> String.replace_prefix("---", "")
        |> String.replace_suffix("---", "")
        |> String.replace_prefix("\n", "")
        |> String.replace_suffix("\n", "")

      {:ok, settings, String.replace_prefix(text, front, "")}
    else
      _none -> :none
    end
  end

  @doc "The parser the app env names."
  @spec parser() :: parser()
  def parser,
    do: Application.get_env(:mishka_automation, __MODULE__, []) |> Keyword.get(:parser, :auto)

  @doc """
  The module that reads for `parser`. MDEx picks one for the whole server by `config :mdex`, which belongs to the host, so
  the parser is asked itself.

      iex> MishkaAutomation.Markdown.module(:pure)
      MDExPure
  """
  @spec module(parser()) :: module()
  def module(:pure), do: MDExPure
  def module(_native_or_auto), do: if(native?(), do: MDExNative, else: MDExPure)

  @doc "Writes one line to the server's log when the pure Elixir parser reads in the place of the native one, with what to add."
  @spec tell(parser()) :: :ok
  def tell(parser \\ parser()) do
    if parser != :pure and module(parser) == MDExPure,
      do: Logger.warning(@pure),
      else: :ok
  end

  # The package may be there with a binary this server cannot load: then its NIF module is not.
  defp native?, do: Code.ensure_loaded?(MDExNative) and Code.ensure_loaded?(MDExNative.Native)
end
