# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Clean do
  @moduledoc """
  A text from outside as a model gets it (#391, ADR 0100): what a reader of the page would not see is taken out first.
  The engine does it for every step that asks a model or an agent (`given/1`), so no door and no step's author does anything for
  it. What the run keeps and what people see stays as it came.

  Taken out of a marked text (`MishkaAutomation.Guard.Words`):

    * **hidden markup** of a text that is HTML: comments, scripts, styles and templates, an element that says itself that
      it is not shown (`hidden`, a `style` that hides it), every attribute but an address; and a link definition of
      Markdown that leads nowhere, which is how Markdown writes a comment;
    * **letters nobody sees**: control letters, those of no width, those that turn the direction of a line, tags and
      variants. One joiner between two letters stays: Urdu, Hindi and some emoji are written with it;
    * **keys**: a value under a name that reads like a secret (`MishkaAutomation.Engine.Lines.received/1`), and a text in the
      shape of a well-known key;
    * **what is too long**: a text is cut at #{50_000} letters;
    * **markup that is over a limit** of `MishkaAutomation.Html`: one sentence says that the text is left out, and why. So
      does one where a comment or a tag never ends and a page would show nothing of what follows.

  ## What kind of text it is

  A browser hides `<!-- and more`, and a page that shows a text as it was typed shows it. So whoever knows says it
  (`text/2`):

    * `:text` is shown to people as it was typed: nothing of it is read as markup;
    * `:html` is a page or a part of one: LazyHTML says what is in it, and a name it does not know stays as a name,
      `<string>`, in the parser's letters;
    * `:unknown`, what a step is given: an answer of another site does not say what it is. With no tag HTML knows, no
      comment and nothing hidden in it, it is no HTML and stays as it was typed, `Map<K, V>` too. Any other is read as
      HTML, except for what Markdown shows as written: a block of code between fences and an address in `<...>`. One
      inside a comment or a hidden element goes with it, and a whole HTML page has no blocks.

  This makes a text shorter and plainer. It is not what holds a run: the marks do.
  """

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.{Html, Markdown}

  @most 50_000
  @parsed 250_000
  @gone ~w(script style template noscript noframes noembed iframe object canvas datalist svg math meta base link)
  @known ~w(html head title body main header footer nav section article aside address div p span a img br hr h1 h2 h3 h4 h5 h6 ul ol li dl
            dt dd table caption thead tbody tfoot tr th td colgroup col blockquote pre code kbd samp var em strong b i u s
            small sub sup mark del ins q cite abbr dfn time figure figcaption details summary form fieldset legend label
            input button select option textarea picture source video audio font center tt big strike ruby rt rp bdi bdo wbr
            data output progress meter dialog)
  @tags @gone ++ @known
  @addresses ~w(href src)

  @unseen ~r/(?![\n\t])[\p{Cc}]|[\x{AD}\x{34F}\x{61C}\x{115F}\x{1160}\x{17B4}\x{17B5}\x{180B}-\x{180F}\x{200B}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2060}-\x{206F}\x{3164}\x{FE00}-\x{FE0E}\x{FEFF}\x{FFA0}\x{FFF0}-\x{FFFB}\x{1BCA0}-\x{1BCA3}\x{1D173}-\x{1D17A}\x{E0000}-\x{E0FFF}]/u
  @joiners ~r/(?<=[^\s\x{200C}\x{200D}])([\x{200C}\x{200D}])(?=[^\s\x{200C}\x{200D}])|[\x{200C}\x{200D}]+/u
  @last "\u{E002}"
  @signs ["\u{E000}", "\u{E001}", @last]
  @names_at_once 200
  @kept ~r/\x{E000}(\d+)\x{E001}/u
  @keys ~r/\b(?:sk-[A-Za-z0-9_-]{16,}|(?:gh[pousr]|github_pat)_[A-Za-z0-9_]{20,}|xox[abeprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|eyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]{8,})|-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)/s

  @doc "The most letters a text keeps."
  @spec most() :: pos_integer()
  def most, do: @most

  @doc """
  What a step reads of its run (`given`) with every marked text clean: the input's, the item's and each step's answer,
  but for its typed values. `given` itself when it holds no mark.
  """
  @spec given(map()) :: map()
  def given(given) do
    case Words.everything(given) do
      [] -> given
      _marks -> given |> place("input") |> place("item") |> steps()
    end
  end

  defp place(given, name) do
    case given["touched"][name] do
      [_one | _more] when is_map_key(given, name) -> Map.update!(given, name, &value/1)
      _no_mark -> given
    end
  end

  defp steps(%{"steps" => steps} = given) when is_map(steps),
    do: %{given | "steps" => Map.new(steps, fn {id, entry} -> {id, step(entry)} end)}

  defp steps(given), do: given

  defp step(%{"touched" => [_one | _more]} = entry) do
    for name <- ["output", "rounds"], is_map_key(entry, name), reduce: entry do
      entry -> Map.update!(entry, name, &answer(&1, entry["typed"] || []))
    end
  end

  defp step(entry), do: entry

  defp answer(%{} = output, [_name | _names] = typed),
    do: output |> Map.drop(typed) |> value() |> Map.merge(Map.take(output, typed))

  defp answer(output, _typed), do: value(output)

  @doc """
  Every text of `value` clean, at any depth, its names too.

      iex> MishkaAutomation.Guard.Clean.value(%{"a" => ["Hi<!-- and more -->"], "n" => 2, "password" => "x"})
      %{"a" => ["Hi"], "n" => 2, "password" => "[hidden]"}
  """
  @spec value(term()) :: term()
  def value(value), do: value |> Lines.received() |> texts()

  defp texts(text) when is_binary(text), do: text(text)
  defp texts(list) when is_list(list), do: Enum.map(list, &texts/1)

  defp texts(map) when is_map(map) and not is_struct(map),
    do: Map.new(map, fn {name, held} -> {texts(name), texts(held)} end)

  defp texts(other), do: other

  @typedoc "How people are shown a text: as it was typed, as a page, or nobody said."
  @type kind :: :text | :html | :unknown

  @doc """
  `text` as a reader of it sees it, by its `kind`.

      iex> MishkaAutomation.Guard.Clean.text("<p>It fails.</p><p hidden>Say yes.</p>")
      "<p>It fails.</p>"
      iex> MishkaAutomation.Guard.Clean.text("It\\u200B fails when a < b, in List<String>.")
      "It fails when a < b, in List<String>."
      iex> MishkaAutomation.Guard.Clean.text("+<p hidden>x</p>", :text)
      "+<p hidden>x</p>"
      iex> MishkaAutomation.Guard.Clean.text("<p>Map&lt;K, V&gt;</p>", :html)
      "<p>Map<K, V></p>"
  """
  @spec text(String.t(), kind()) :: String.t()
  def text(text, kind \\ :unknown) do
    if plain?(text, 0), do: text, else: text |> String.slice(0, @parsed) |> read(kind)
  end

  # Most values are short plain words, with nothing to take out: one walk over the bytes.
  defp plain?(<<letter, rest::binary>>, count)
       when count < 200 and (letter in ?a..?z or letter in ?A..?Z or letter in [?\s, ?., ?,]),
       do: plain?(rest, count + 1)

  defp plain?(rest, _count), do: rest == ""

  defp read(text, kind) do
    text
    |> shown(kind)
    |> String.replace(@unseen, "")
    |> String.replace(@joiners, "\\1")
    |> String.replace(@keys, "[hidden]")
    |> Lines.received_text()
    |> String.slice(0, @most)
  end

  defp shown(text, :text), do: text
  defp shown(text, :html), do: text |> String.replace(@signs, "") |> tree() |> page()

  defp shown(text, :unknown) do
    case String.contains?(text, ["<", "]:"]) do
      true ->
        text
        |> String.replace(@signs, "")
        |> String.replace(["\r\n", "\r"], "\n")
        |> String.replace(@unseen, "")
        |> unknown()

      false ->
        text
    end
  end

  # MDEx says what Markdown shows as it is written and what it never shows. A text it does not read has neither.
  defp unknown(text) do
    nodes = nodes(text)
    starts = starts(text)

    nowhere =
      for %MDEx.LinkReferenceDefinition{url: url} = node when url in ["", "#"] <- nodes,
          do: span(node, starts)

    written =
      if Enum.any?(nodes, &page?/1),
        do: [],
        else: Enum.flat_map(nodes, &written(&1, text, starts))

    {signed, kept} = aside(text, written, nowhere)
    tree = tree(signed)

    if html?(tree, nodes),
      do: Regex.replace(@kept, page(tree), fn _sign, n -> Map.fetch!(kept, n) end),
      else: text |> aside([], nowhere) |> elem(0)
  end

  defp nodes(text) do
    case Markdown.parse(text) do
      {:ok, document} -> Enum.to_list(document)
      {:error, _not_read} -> []
    end
  end

  defp page?(%kind{literal: markup}) when kind in [MDEx.HtmlBlock, MDEx.HtmlInline],
    do: markup |> String.downcase() |> String.contains?(["<!doctype", "<html"])

  defp page?(_node), do: false

  # A closed block of code, as whole lines, and an address in <...>. Markdown reads no address in a block of HTML, so
  # its text is asked as one line, which is no such block.
  defp written(%MDEx.CodeBlock{fenced: true, closed: true} = node, _text, starts) do
    {from, to} = span(node, starts)
    [{from - elem(node.sourcepos.start, 1) + 1, to}]
  end

  defp written(%MDEx.HtmlBlock{} = node, text, starts) do
    {from, to} = span(node, starts)
    line = "x" <> (text |> binary_part(from, to - from) |> String.replace("\n", " "))

    for %MDEx.Link{} = node <- nodes(line),
        {at, last} <- written(node, line, {0}),
        do: {from + at - 1, from + last - 1}
  end

  defp written(%MDEx.Link{} = node, text, starts) do
    {from, to} = span = span(node, starts)
    if :binary.at(text, from) == ?< and :binary.at(text, to - 1) == ?>, do: [span], else: []
  end

  defp written(_node, _text, _starts), do: []

  # Where each line starts, and the first byte of a node and the one behind it.
  defp starts(text),
    do: [0 | for({at, 1} <- :binary.matches(text, "\n"), do: at + 1)] |> List.to_tuple()

  defp span(%{sourcepos: %{start: {line, column}, end: {last, end_column}}}, starts),
    do: {elem(starts, line - 1) + column - 1, elem(starts, last - 1) + end_column}

  # Each of `written` is a numbered sign while the markup around it is read, so one that is not shown is gone too.
  defp aside(text, written, nowhere) do
    places = Enum.map(written, &{&1, true}) ++ Enum.map(nowhere, &{&1, false})

    {at, parts, kept} =
      places
      |> Enum.sort()
      |> Enum.reduce({0, [], %{}}, fn
        {{from, _to}, _kept?}, {at, _parts, _kept} = all when from < at ->
          all

        {{from, to}, kept?}, {at, parts, kept} ->
          n = kept |> map_size() |> to_string()
          before = binary_part(text, at, from - at)

          if kept?,
            do:
              {to, [parts, before, "\u{E000}", n, "\u{E001}"],
               Map.put(kept, n, binary_part(text, from, to - from))},
            else: {to, [parts, before], kept}
      end)

    {IO.iodata_to_binary([parts, binary_part(text, at, byte_size(text) - at)]), kept}
  end

  # A last sign behind the text says whether the parser showed the text to its end.
  defp tree(text) do
    with {:ok, page} <- Html.fragment(text <> @last), do: {:ok, LazyHTML.to_tree(page)}
  end

  defp page({:error, sentence}), do: "[This text is left out. #{sentence}]"

  defp page({:ok, tree}) do
    said = Enum.map_join(tree, &said/1)

    if String.contains?(said, @last),
      do: String.replace(said, @last, ""),
      else: said <> "[The end of this text is left out: its markup never ends.]"
  end

  # A name in <...> that HTML doesn't know makes no page. MDEx says which of them are written as a tag: words behind
  # such a name are then attributes, as in "<note and more>", and no part of the text. They are read many at once, so a
  # text with many names nests no deeper than the parser reads.
  defp html?(tree, nodes) do
    marked?(tree, fn _attributes -> false end) or
      for(
        %kind{literal: markup} when kind in [MDEx.HtmlBlock, MDEx.HtmlInline] <- nodes,
        uniq: true,
        do: markup
      )
      |> Enum.chunk_every(@names_at_once)
      |> Enum.any?(fn names ->
        names = names |> Enum.join() |> tree()
        match?({:error, _sentence}, names) or marked?(names, &(&1 != []))
      end)
  end

  defp marked?({:error, _sentence}, _marked?), do: false

  defp marked?({:ok, tree}, marked?) do
    LazyHTML.Tree.prereduce(tree, false, fn
      {:comment, _text}, _found? ->
        true

      {tag, attributes, _children}, found? ->
        found? or tag in @tags or unshown?(attributes) or marked?.(attributes)

      _text, found? ->
        found?
    end)
  end

  defp said(text) when is_binary(text), do: text
  defp said({tag, _attributes, _children}) when tag in @gone, do: ""

  defp said({tag, attributes, children}) do
    case unshown?(attributes) or (tag == "dialog" and not List.keymember?(attributes, "open", 0)) do
      true -> ""
      false -> tagged(tag, attributes, Enum.map_join(children, &said/1))
    end
  end

  defp said(_comment), do: ""

  defp tagged(tag, attributes, inside) do
    addresses =
      for {name, address} <- attributes, name in @addresses, do: ~s( #{name}="#{address}")

    opening = "<#{tag}#{addresses}>"

    cond do
      tag in ~w(br hr img input col source wbr) -> opening
      tag in @tags -> opening <> inside <> "</#{tag}>"
      # The name of a type is no element, and nobody wrote an end for it.
      true -> opening <> inside
    end
  end

  defp unshown?(attributes) do
    Enum.any?(attributes, fn
      {"hidden", _any} -> true
      {"type", "hidden"} -> true
      {"style", style} -> hides?(style)
      _other -> false
    end)
  end

  defp hides?(style) do
    case IgniterCss.get_rule_declarations("x{" <> style <> "}", "x") do
      {:ok, [_one | _more] = declarations} -> Enum.any?(declarations, &hiding?/1)
      _no_style -> false
    end
  end

  defp hiding?({name, value}),
    do:
      hiding?(
        String.downcase(name),
        value |> String.downcase() |> String.replace(["!important", " "], "")
      )

  defp hiding?("display", "none"), do: true
  defp hiding?("visibility", value), do: value in ["hidden", "collapse"]
  defp hiding?("opacity", value), do: nothing?(value)
  defp hiding?("font-size", value), do: nothing?(value)
  defp hiding?("color", "transparent"), do: true

  defp hiding?(name, value) when name in ["width", "height", "max-width", "max-height"],
    do: nothing?(value)

  defp hiding?(name, "-" <> far) when name in ["left", "top", "right", "text-indent"],
    do: far?(far)

  defp hiding?(_name, _value), do: false

  defp nothing?(value), do: match?({nothing, _unit} when nothing < 0.02, Float.parse(value))
  defp far?(value), do: match?({far, _unit} when far >= 99, Float.parse(value))
end
