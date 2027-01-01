# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Html do
  @moduledoc """
  The one way to read HTML here. A page comes from outside, so its size, its nesting and its attributes are limited, the
  last two by the parser's own limits (`LazyHTML.from_document/2`). What comes back is a `LazyHTML`, to query or to walk.

  How large a page may be is 1 MB, or what its site says under "Largest web page to read"
  (`MishkaAutomation.Settings.SiteLimits.page_bytes/1`), handed over as `most_bytes:`. The parser's limits are the same for every
  site:

      config :mishka_automation, MishkaAutomation.Html, max_depth: 256

    * `max_depth` - how deep the elements of a page nest, 512;
    * `max_attributes` - how many attributes one tag has, 500;
    * `memory` - how many bytes the tree takes for each byte of the page, 80, and never more than 256 MB;
    * `timeout` - how many milliseconds the reading takes, 1000.

  A caller that gets `{:error, sentence}` has no page: it says the sentence, or has no result. It never goes on with
  the text as it came.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [number: 1, plain: 3]

  @most_bytes 1_000_000
  @limits [
    max_depth: 512,
    max_attributes: 500,
    memory: 80,
    timeout: 1_000
  ]
  # What a tree takes however small its page is.
  @base 16_000_000
  @most_memory 256_000_000
  @most_marks 500_000

  @doc """
  A whole page.

      iex> {:ok, page} = MishkaAutomation.Html.document("<title>Mugs</title><p>Blue")
      iex> page |> LazyHTML.query("title") |> LazyHTML.text()
      "Mugs"
      iex> MishkaAutomation.Html.document(String.duplicate("<div>", 5_000))
      {:error, "This page is nested too deeply to be read."}
  """
  @spec document(binary(), keyword()) :: {:ok, LazyHTML.t()} | {:error, String.t()}
  def document(html, options \\ []),
    do: read(html, &LazyHTML.from_document/2, options[:most_bytes] || @most_bytes)

  @doc """
  A part of a page, such as the content of a post.

      iex> {:ok, part} = MishkaAutomation.Html.fragment("<p>Blue</p> mugs")
      iex> LazyHTML.to_tree(part)
      [{"p", [], ["Blue"]}, " mugs"]
  """
  @spec fragment(binary()) :: {:ok, LazyHTML.t()} | {:error, String.t()}
  def fragment(html), do: read(html, &LazyHTML.from_fragment/2, @most_bytes)

  @doc ~S"""
  The words of a text that may hold HTML, without its tags and its comments. One that is not read answers as it came.

      iex> MishkaAutomation.Html.words(~s(<b title="1 > 0">Tea</b> &amp; mugs))
      "Tea & mugs"
  """
  @spec words(binary()) :: String.t()
  def words(text) do
    case fragment(text) do
      {:ok, part} -> LazyHTML.text(part)
      {:error, _sentence} -> text
    end
  end

  @doc "How many bytes a page may have where its site says nothing else."
  @spec most_bytes() :: pos_integer()
  def most_bytes, do: @most_bytes

  @doc "The name of the setting a site says it with."
  @spec setting() :: String.t()
  def setting, do: plain("default", gettext_noop("Largest web page to read"), [])

  @doc """
  Whether `sentence` says that a page is over the size, so a page can show the way to the setting.

      iex> {:error, sentence} = MishkaAutomation.Html.document("<p>Blue mugs", most_bytes: 9)
      iex> MishkaAutomation.Html.over?(sentence)
      true
      iex> MishkaAutomation.Html.over?("The page could not be read.")
      false
  """
  @spec over?(String.t() | nil) :: boolean()
  def over?(sentence), do: is_binary(sentence) and String.contains?(sentence, setting())

  defp read(html, reader, most) do
    cond do
      byte_size(html) > most -> {:error, large(byte_size(html), most)}
      marks(html) > @most_marks -> {:error, said(:attributes)}
      true -> parsed(html, reader)
    end
  end

  defp marks(html), do: html |> :binary.matches(["<", <<0>>]) |> length()

  # The library raises at a limit: it has no other answer.
  defp parsed(html, reader) do
    limits = Keyword.merge(@limits, Application.get_env(:mishka_automation, __MODULE__, []))
    {share, limits} = Keyword.pop!(limits, :memory)
    memory = min(share * byte_size(html) + @base, @most_memory)
    {:ok, reader.(html, [{:max_memory, memory} | limits])}
  rescue
    error in RuntimeError -> {:error, error |> Exception.message() |> limit() |> said()}
  end

  defp limit("failed to parse html, elements nest deeper" <> _limit), do: :depth
  defp limit("failed to parse html, a tag has more attributes" <> _limit), do: :attributes
  defp limit("failed to parse html, repeated <html> or <body>" <> _limit), do: :attributes
  defp limit("failed to parse html, the document takes more" <> _limit), do: :memory
  defp limit("failed to parse html, parsing took longer" <> _limit), do: :timeout
  defp limit(_other), do: :unread

  defp said(:depth),
    do: plain("default", gettext_noop("This page is nested too deeply to be read."), [])

  defp said(:attributes),
    do:
      plain("default", gettext_noop("This page has too many tags or attributes to be read."), [])

  defp said(:memory),
    do: plain("default", gettext_noop("This page has too many elements to be read."), [])

  defp said(:timeout),
    do: plain("default", gettext_noop("Reading this page took too long, so it was stopped."), [])

  defp said(:unread), do: plain("default", gettext_noop("This page could not be read."), [])

  defp large(size, most) do
    plain(
      "default",
      gettext_noop(
        "This page is {$size} MB, and at most {$most} MB is read. The setting is \"{$setting}\" in Settings, under Limits."
      ),
      size: megabytes(size),
      most: megabytes(most),
      setting: setting()
    )
  end

  # Written up, so a page just over the limit is never said to be as large as it.
  defp megabytes(bytes) do
    case Float.ceil(bytes / 1_000_000, 1) do
      whole when trunc(whole) == whole -> whole |> trunc() |> number()
      part -> number(part)
    end
  end
end
