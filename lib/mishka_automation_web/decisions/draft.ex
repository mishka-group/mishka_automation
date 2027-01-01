# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.Draft do
  @moduledoc """
  The text a person reads with "Look at it" on a decision card (#295), as it will look: a text with
  HTML in it is drawn as its headings, lists and links, any other text as it is written, line by
  line.

  The text may come from a page a stranger wrote, so its HTML is cleaned before it is drawn
  (`MishkaAutomationWeb.Decisions.Draft.Scrubber`), and what the cleaning left out is still there to
  read: "As written, with its HTML" opens the text as the run will use it. The card itself shows how
  the text begins (`opening/1`), so nobody approves a title without seeing that a text goes with it.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Decisions.Draft.Scrubber
  alias MishkaCmsCore.PlainText

  attr(:text, :string, required: true)

  attr(:links?, :boolean,
    default: true,
    doc: "False for words from outside: no link of theirs is live."
  )

  @doc "The text drawn, with its own HTML under it when it has any."
  # sobelow_skip ["XSS.Raw"]
  def draft(assigns) do
    assigns = assign(assigns, :html, assigns.text |> html() |> linked(assigns.links?))

    ~H"""
    <div
      :if={@html}
      class={[
        "text-[12.5px] font-medium leading-5 text-[#3a382f] [overflow-wrap:anywhere]",
        "[&_h1]:mb-2 [&_h1]:mt-4 [&_h1]:text-[18px] [&_h1]:font-bold [&_h1]:leading-6",
        "[&_h2]:mb-1.5 [&_h2]:mt-4 [&_h2]:text-[15.5px] [&_h2]:font-bold",
        "[&_:is(h3,h4,h5,h6)]:mb-1 [&_:is(h3,h4,h5,h6)]:mt-3 [&_:is(h3,h4,h5,h6)]:text-[13px] [&_:is(h3,h4,h5,h6)]:font-bold",
        "[&_p]:my-2 [&_ul]:my-2 [&_ul]:list-disc [&_ul]:ps-5 [&_ol]:my-2 [&_ol]:list-decimal [&_ol]:ps-5",
        "[&_a]:font-bold [&_a]:text-[#4f4bcc] [&_a]:underline",
        "[&_blockquote]:my-2 [&_blockquote]:border-s-2 [&_blockquote]:border-[#ecebe6] [&_blockquote]:ps-3",
        "[&_pre]:my-2 [&_pre]:whitespace-pre-wrap [&_pre]:rounded-lg [&_pre]:bg-[#f6f5f2] [&_pre]:p-2.5",
        "[&_:is(td,th)]:border [&_:is(td,th)]:border-[#ecebe6] [&_:is(td,th)]:px-2 [&_:is(td,th)]:py-1",
        "[&>*:first-child]:mt-0 [&>*:last-child]:mb-0"
      ]}
      data-testid="drawer-look-html"
    >
      {Phoenix.HTML.raw(@html)}
    </div>
    <details :if={@html} data-testid="drawer-look-source">
      <summary class="cursor-pointer text-[11.5px] font-bold text-[#4f4bcc]">
        {gettext("As written, with its HTML")}
      </summary>
      <p class="mb-0 mt-1.5 text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]">
        {gettext("Above, pictures are not loaded, and scripts and styles are left out.")}
      </p>
      <pre
        class={[
          Components.mono_font(),
          "mb-0 mt-1.5 max-h-[320px] overflow-auto whitespace-pre-wrap rounded-xl bg-[#f6f5f2] px-3 py-2.5 text-[11px] leading-[1.55] text-[#3a382f] [overflow-wrap:anywhere]"
        ]}
        phx-no-format
      >{@text}</pre>
    </details>
    <p
      :if={!@html}
      class="m-0 whitespace-pre-wrap text-[12.5px] font-medium leading-5 text-[#3a382f] [overflow-wrap:anywhere]"
      data-testid="drawer-look-text"
      phx-no-format
    >{@text}</p>
    """
  end

  defp linked("" <> html, false), do: HtmlSanitizeEx.Scrubber.scrub(html, __MODULE__.Unlinked)
  defp linked(html, _live), do: html

  @opening 400

  @doc """
  How `text` begins, as plain words on one line, at most #{@opening} letters.

      iex> MishkaAutomationWeb.Decisions.Draft.opening("<h2>Teapot</h2><p>Holds <b>one</b> litre.</p>")
      "Teapot Holds one litre."
      iex> MishkaAutomationWeb.Decisions.Draft.opening("<a>Shop</a><p>Holds <b>t</b>ea.</p>")
      "Shop Holds tea."
      iex> MishkaAutomationWeb.Decisions.Draft.opening("1 < 2 and so on")
      "1 < 2 and so on"
  """
  @spec opening(String.t()) :: String.t()
  def opening(text) do
    words = text |> html() |> words(text) |> String.split() |> Enum.join(" ")

    case String.length(words) > @opening do
      true -> String.slice(words, 0, @opening - 1) <> "…"
      false -> words
    end
  end

  defp words(nil, text), do: text

  defp words(html, _text),
    do: html |> HtmlSanitizeEx.Scrubber.scrub(__MODULE__.Apart) |> PlainText.from_html()

  @doc """
  `text`'s HTML, cleaned (`MishkaAutomationWeb.Decisions.Draft.Scrubber`); nil for a text with no tag in
  it, or one the cleaning leaves nothing of.

      iex> alias MishkaAutomationWeb.Decisions.Draft
      iex> Draft.html("<h1>Teapot</h1><script>alert(1)</script>")
      "<h1>Teapot</h1>"
      iex> Draft.html("Tea & 1 < 2")
      nil
  """
  @spec html(String.t()) :: String.t() | nil
  def html(text) do
    case PlainText.text(text) do
      ^text -> nil
      _tags_taken_out -> text |> Scrubber.sanitize() |> present()
    end
  end

  defp present(html), do: if(String.trim(html) == "", do: nil, else: html)
end

defmodule MishkaAutomationWeb.Decisions.Draft.Scrubber do
  @moduledoc """
  What a draft's HTML is drawn through on a decision card: the CMS's own cleaning,
  `HtmlSanitizeEx.basic_html/1` (headings, lists, links, tables, emphasis, with no class, style or
  id, so a draft never covers or restyles the page that asks about it), and, since a stranger may
  have written it:

    * a script, a style and anything that loads another document go with what they hold;
    * a picture is not loaded, which would tell its server who reads the card and when: its words
      stand in its place, or its address;
    * a link goes only to another page on the web or an email address, in a tab of its own that
      learns nothing of this one; a link into the site itself (`/admin/…`) keeps its words only. Its
      address stands behind its words, whatever it is, since the text it is written in keeps it.
  """
  use HtmlSanitizeEx, extend: :basic_html
  use Gettext, backend: MishkaCmsCore.Gettext

  @removed ~w(script style template noscript iframe frame frameset object embed applet svg math title)
  @link ~r/\A(https?:\/\/|mailto:)/i

  def scrub({tag, _attributes, _children}) when tag in @removed, do: ""

  def scrub({"img", attributes, _children}),
    do: [" ", {"em", [], [gettext("Picture: {$what}", what: picture(Map.new(attributes)))]}, " "]

  def scrub({"a", attributes, children}) do
    case Map.new(attributes) do
      %{"href" => href} -> link(String.trim(href), children)
      _no_address -> {"span", [], children}
    end
  end

  defp picture(%{"alt" => alt}) when alt != "", do: alt
  defp picture(%{"src" => src}) when src != "", do: src
  defp picture(_attributes), do: gettext("no words")

  defp with_address([href], href), do: [href]
  defp with_address(children, ""), do: children
  defp with_address(children, href), do: List.wrap(children) ++ [" (", href, ")"]

  defp link(href, children) do
    case Regex.match?(@link, href) do
      true ->
        {"a", [{"href", href}, {"target", "_blank"}, {"rel", "noopener noreferrer nofollow"}],
         with_address(children, href)}

      false ->
        {"span", [], with_address(children, href)}
    end
  end
end

defmodule MishkaAutomationWeb.Decisions.Draft.Unlinked do
  @moduledoc "Keeps the words of each link of a cleaned draft, and no link."
  @behaviour HtmlSanitizeEx.Scrubber

  @impl true
  def before_scrub(html), do: html

  @impl true
  def scrub({"a", _attributes, children}), do: {"span", [], children}
  def scrub(node), do: node

  @impl true
  def scrub_attributes(_tag, attributes), do: attributes

  @impl true
  def scrub_attribute(_tag, attribute), do: attribute
end

defmodule MishkaAutomationWeb.Decisions.Draft.Apart do
  @moduledoc """
  Puts a space before each block of a cleaned draft, such as a paragraph, so the words in front of it stay
  apart once its tags are gone: `MishkaCmsCore.PlainText.from_html/1` only ends a block with one.
  """
  @behaviour HtmlSanitizeEx.Scrubber

  alias MishkaCmsCore.PlainText.Blocks

  @impl true
  def before_scrub(html), do: html

  @impl true
  def scrub(node) do
    case Blocks.scrub(node) do
      [_children, " "] -> [" ", node]
      _words_or_inline -> node
    end
  end

  @impl true
  def scrub_attributes(_tag, attributes), do: attributes

  @impl true
  def scrub_attribute(_tag, attribute), do: attribute
end
