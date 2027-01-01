# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Handed do
  @moduledoc """
  What a step hands on, as a decision card says it (#308, #310): the card of a "Use a CMS tool"
  step (`MishkaAutomation.StepType.ToolCall`), of a message, an email, a notification and a call to
  a web address, the one of an agent's tools and the one of a call of the MCP hub all read it here.
  The values are a map, or a list of `{name, value}` in the order they are said. A value that
  stands beside another one, the new one and the one the record has now, is `{name, value, other}`:
  of two long ones the line shows the part where they differ.

    * `lines/3`: the values in words, one line each: "Title: Autumn news". A person says yes or no
      on them, so each value stands on one line (none can pass for another line of the card), with
      no letter nobody sees, and whatever does not fit says so and names `place`, the card's button
      that opens the whole. A text with HTML is said without its tags, a link with its address
      (`MishkaAutomation.Tools.PageText`), and a line says which ones are.
    * `listed/2`: the whole, behind that button, as a list of names and values, a long text with its
      line breaks. A card shows it as text and never runs it.
    * `look/2`: the whole as JSON, for an agent's calls, which are data and no list of values.
    * `seal/1`: a mark of the whole, secrets included, so a step can tell after the yes whether it
      still hands on what the card showed.

  A value under a name that reads like a secret is hidden in the words and in the whole, and a line
  of the card names it and says why, by the one
  rule of every place that shows a run's data (`MishkaAutomation.Engine.Lines.received/1`, and
  `received_text/1` inside a text). The mark cannot be read back, nor guessed without the server's
  own key.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Tools.PageText

  @most_look 20_000
  @most_lines 8
  @most_value 300
  @around 40
  @first ["title", "name", "label", "subject", "to", "slug", "id", "text", "body"]
  @unseen ~r/[\p{Cc}\p{Zs}\x{200B}\x{200E}\x{200F}\x{2028}-\x{202E}\x{2060}-\x{2069}\x{FEFF}\x{AD}\x{34F}\x{61C}\x{180E}\x{3164}\x{FFA0}\x{FFF9}-\x{FFFB}\x{E0000}-\x{E007F}]+/u
  @line_end ~r/\r\n?|[\x{85}\x{2028}\x{2029}]/u
  @unseen_in_line ~r/(?!\n)[\p{Cc}\x{200B}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2060}-\x{2069}\x{FEFF}\x{AD}\x{34F}\x{61C}\x{180E}\x{3164}\x{FFA0}\x{FFF9}-\x{FFFB}\x{E0000}-\x{E007F}]/u
  @hidden ~r/[\p{Cc}\x{200B}\x{200E}\x{200F}\x{2028}-\x{202E}\x{2060}-\x{2069}\x{FEFF}\x{AD}\x{34F}\x{61C}\x{180E}\x{3164}\x{FFA0}\x{FFF9}-\x{FFFB}\x{E0000}-\x{E007F}]/u
  @salt "mishka automation handed "

  @doc """
  The `arguments` of a call in words, a line each: those a person knows a record by first, eight at
  most, each value `most` letters at most. `place` is where the rest is read. An action's own
  arguments may sit under `"input"`, beside the hub's options: both are said.
  """
  @spec lines(term(), String.t(), pos_integer()) :: [String.t()]
  def lines(arguments, place, most \\ @most_value) do
    pairs = arguments(arguments)
    {shown, rest} = Enum.split(pairs, @most_lines)

    shown
    |> Enum.map(fn
      {name, value} -> line(said_name(name), value, place, most)
      {name, value, other} -> said_name(name) <> ": " <> differing(value, other, place, most)
    end)
    |> Kernel.++(nothing(shown))
    |> Kernel.++(more(length(rest), place))
    |> Kernel.++(untagged(shown, place))
    |> Kernel.++(unshown(pairs))
  end

  # Which values the card says without their HTML tags.
  defp untagged(shown, place) do
    case for pair <- shown, read?(pair), do: pair |> elem(0) |> said_name() do
      [] ->
        []

      names ->
        [
          plain(
            "default",
            gettext_noop(
              "Said without HTML tags: {$names}. A link's address stands behind its words. The text as it is written is in \"{$place}\"."
            ),
            names: names |> Enum.uniq() |> Enum.map_join(", ", &~s("#{&1}")),
            place: place
          )
        ]
    end
  end

  defp read?({_name, value}), do: tagged?(value)
  defp read?({_name, value, other}), do: tagged?(value) and not only_tags_differ?(value, other)

  defp tagged?(value) when is_binary(value), do: PageText.words(value) != :as_written
  defp tagged?(value) when is_list(value), do: Enum.any?(value, &tagged?/1)

  defp tagged?(value) when is_map(value) and not is_struct(value),
    do: Enum.any?(value, fn {_name, held} -> tagged?(held) end)

  defp tagged?(_value), do: false

  # Two values that say the same in other tags: both are said as they are written.
  defp only_tags_differ?(value, other), do: value != other and words(value) == words(other)

  # Which values the card hides, and why: a yes hands them on whole all the same.
  defp unshown(pairs) do
    case for pair <- pairs, pair |> elem(1) |> hidden?(), do: pair |> elem(0) |> said_name() do
      [] ->
        []

      names ->
        [
          plain(
            "default",
            gettext_noop(
              "Hidden here: {$names}. Such a value is a password or a key, or stands under a name that reads like one. A yes hands it on whole."
            ),
            names: names |> Enum.uniq() |> Enum.join(", ")
          )
        ]
    end
  end

  defp hidden?(value) when is_binary(value),
    do: value |> Lines.received_text() |> String.contains?("[hidden]")

  defp hidden?(value) when is_list(value), do: Enum.any?(value, &hidden?/1)

  defp hidden?(value) when is_map(value) and not is_struct(value),
    do: Enum.any?(value, fn {_name, held} -> hidden?(held) end)

  defp hidden?(_value), do: false

  @doc "One line of a card: `label`, and `value` in words, `most` letters of it at most."
  @spec line(String.t(), term(), String.t(), pos_integer()) :: String.t()
  def line(label, value, place, most \\ @most_value),
    do: label <> ": " <> cut(words(value), place, most)

  @doc """
  `text` on one line, with no letter nobody sees.

      iex> MishkaAutomation.Tools.Handed.clean("One\\n2.\\u200B Two ")
      "One 2. Two"
  """
  @spec clean(term()) :: String.t()
  def clean(text) do
    text = to_string(text)

    if one_line?(text),
      do: String.trim(text),
      else: text |> String.replace(@unseen, " ") |> String.trim()
  end

  @doc """
  `text` with a space for each letter nobody sees, its line breaks kept: for a value that is shown
  as it is and never has to be sent back letter by letter.
  """
  @spec visible(String.t()) :: String.t()
  def visible(text),
    do: if(seen?(text), do: text, else: String.replace(text, @unseen_in_line, " "))

  # Most texts are plain ASCII with nothing to take out, and the catalogue asks for every text of
  # every outside tool's inputs: walking the bytes costs a small part of the expression.
  defp seen?(<<letter, rest::binary>>) when letter in 32..126 or letter == ?\n, do: seen?(rest)
  defp seen?(rest), do: rest == ""

  defp one_line?(<<"  ", _rest::binary>>), do: false
  defp one_line?(<<letter, rest::binary>>) when letter in 32..126, do: one_line?(rest)
  defp one_line?(rest), do: rest == ""

  @doc """
  Whether `text` holds a letter nobody sees or a line break, so it cannot be shown on one line as
  it is. A space of any kind is seen.

      iex> MishkaAutomation.Tools.Handed.hidden_letters?("city\u200B")
      true
      iex> MishkaAutomation.Tools.Handed.hidden_letters?("Straße 5")
      false
  """
  @spec hidden_letters?(String.t()) :: boolean()
  def hidden_letters?(text), do: String.match?(text, @hidden)

  @doc """
  The card's `look` with the whole of `arguments` as a list of names and values: its button says
  `place`. A text keeps its line breaks, a value of several parts has a line for each, and what is
  longer than a card keeps (`most` letters in all) is cut, and says so.
  """
  @spec listed(term(), String.t(), pos_integer()) :: map()
  def listed(arguments, place, most \\ @most_look) do
    {rows, left} =
      arguments
      |> arguments()
      |> Enum.map_reduce(most, fn pair, left ->
        text = pair |> elem(1) |> whole()

        {%{
           "name" => pair |> elem(0) |> said_name(),
           "value" => String.slice(text, 0, max(left, 0))
         }, left - String.length(text)}
      end)

    %{"label" => place, "rows" => rows} |> cut_look(-left)
  end

  defp whole(value) when is_binary(value) and value != "" do
    value
    |> Lines.received_text()
    |> String.replace(@line_end, "\n")
    |> String.replace(@unseen_in_line, " ")
    |> String.trim()
  end

  defp whole([_one | _more] = value), do: Enum.map_join(value, "\n", &("- " <> within(&1)))

  defp whole(%{} = value) when value != %{},
    do: Enum.map_join(value, "\n", fn {name, held} -> clean(name) <> ": " <> within(held) end)

  defp whole(value), do: words(value)

  # A value inside another one: its own lines stand under it, so none passes for a value beside it.
  defp within(value) when is_binary(value) or value in [nil, [], %{}],
    do: value |> whole() |> String.replace("\n", "\n  ")

  defp within(value) when is_list(value) or is_map(value),
    do: "\n  " <> (value |> whole() |> String.replace("\n", "\n  "))

  defp within(value), do: whole(value)

  @doc """
  The card's `look` with the whole of `data` as JSON: its button says `place`. JSON longer than a
  card keeps is cut, and says so.
  """
  @spec look(term(), String.t()) :: map()
  def look(data, place) do
    code = data |> Shapes.to_data() |> hidden() |> Jason.encode!(pretty: true)

    %{"label" => place, "code" => String.slice(code, 0, @most_look)}
    |> cut_look(String.length(code) - @most_look)
  end

  defp cut_look(look, more) when more > 0,
    do:
      Map.put(
        look,
        "text",
        plain(
          "default",
          gettext_noop(
            "This is longer than a card keeps: the last {$count} letters are cut. Say yes only if you know what they hold."
          ),
          count: more
        )
      )

  defp cut_look(look, _fits), do: look

  @doc """
  The mark of `data`: the same for the same values, whether a run holds them or read them back, and
  another one for any other.
  """
  @spec seal(term()) :: String.t()
  def seal(data) do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    kept = data |> Shapes.to_data() |> Jason.encode!() |> JSON.decode!() |> numbers()

    :hmac
    |> :crypto.mac(
      :sha256,
      endpoint.config(:secret_key_base),
      @salt <> :erlang.term_to_binary(kept, [:deterministic])
    )
    |> Base.encode16(case: :lower)
  end

  @doc """
  The mark of `data` on the record a change is about, whose marks when it was read are `seen`
  (`MishkaAutomation.Hub.Seen.of/2`): another one for other values, and another one for the same
  values once the record changed. No marks, for what changes no record, leave `seal/1`'s.
  """
  @spec seal(term(), %{String.t() => String.t()} | nil) :: String.t()
  def seal(data, nil), do: seal(data)

  def seal(data, seen), do: data |> seal() |> joined(seen)

  defp joined(handed, seen),
    do: handed <> "." <> (seen |> Enum.sort() |> Enum.map(&Tuple.to_list/1) |> seal())

  @doc """
  The mark of a card, `mark` (`seal/2`), once what it asks about is as `seen` says and what it hands
  on is as it was.
  """
  @spec reseal(String.t(), %{String.t() => String.t()}) :: String.t()
  def reseal(mark, seen), do: joined(mark |> marks() |> hd(), seen)

  @doc """
  What the card drawn again says first, from the mark `before`, which the person answered, and `card`
  as it is now (its `handed` of `seal/2` and the tool it `calls`): that the record changed since, that
  the outside server's tool did, or that the step hands on something else.
  """
  @spec changed(String.t() | nil, map()) :: String.t()
  def changed(before, card) do
    with [handed, _seen] <- marks(before),
         [^handed, _seen_now] <- marks(card[:handed]) do
      changed(card)
    else
      _handed_other ->
        plain(
          "default",
          gettext_noop("What this step does changed since its card. It asks again."),
          []
        )
    end
  end

  defp changed(%{calls: [%{does: words}]}) when is_binary(words), do: tool_changed()

  defp changed(_changes_a_record),
    do:
      plain(
        "default",
        gettext_noop(
          "The record changed since this was asked. What stands here now is how it is now."
        ),
        []
      )

  @doc "What a card says once the outside server's tool it asks about is not as it said."
  @spec tool_changed() :: String.t()
  def tool_changed,
    do:
      plain(
        "default",
        gettext_noop(
          "The tool changed after this was asked: its server's address, its words or what it takes. This is what it says now."
        ),
        []
      )

  defp marks(mark) when is_binary(mark), do: String.split(mark, ".")
  defp marks(_none), do: []

  # The database reads a whole number written as a float back as a whole number.
  defp numbers(value) when is_float(value) and trunc(value) == value, do: trunc(value)
  defp numbers(value) when is_list(value), do: Enum.map(value, &numbers/1)

  defp numbers(value) when is_map(value),
    do: Map.new(value, fn {name, held} -> {name, numbers(held)} end)

  defp numbers(value), do: value

  defp arguments([pair | _more] = pairs) when is_tuple(pair) do
    for pair <- pairs do
      case pair do
        {name, value} -> {name, kept(name, value)}
        {name, value, other} -> {name, kept(name, value), kept(name, other)}
      end
    end
  end

  defp arguments(%{} = arguments) do
    {input, options} = arguments |> Lines.received() |> Map.pop("input", %{})

    own =
      case input do
        %{} -> Enum.to_list(input)
        other -> [{"input", other}]
      end

    ordered(own) ++ ordered(options)
  end

  defp arguments(none) when none in [nil, []], do: []
  defp arguments(other), do: [{"input", Lines.received(other)}]

  # A value as every place that shows a run's data says it, by its name.
  defp kept(name, value), do: %{name => value} |> Lines.received() |> Map.fetch!(name)

  @doc "`values` (a map, or its pairs) in the order a card says them: those a person knows a record by first."
  @spec ordered(Enumerable.t({String.t(), term()})) :: [{String.t(), term()}]
  def ordered(values), do: Enum.sort_by(values, &order/1)

  defp order({name, _value}),
    do: {Enum.find_index(@first, &(&1 == name)) || length(@first), name}

  @doc """
  The name of a value as a card says it. The name of a file stays as it is.

      iex> MishkaAutomation.Tools.Handed.said_name("post_id")
      "Post id"
  """
  @spec said_name(term()) :: String.t()
  def said_name(name) do
    name = name |> to_string() |> clean() |> String.slice(0, 60)

    if String.contains?(name, "."),
      do: name,
      else: name |> String.replace("_", " ") |> String.capitalize()
  end

  defp nothing([]), do: [plain("default", gettext_noop("It sends no values."), [])]
  defp nothing(_shown), do: []

  defp more(0, _place), do: []

  defp more(count, place),
    do: [
      plain(
        "default",
        gettext_noop(
          ~s|.input {$count :number}\n.match $count\none {{And 1 more value, in "{$place}".}}\n* {{And {$count} more values, in "{$place}".}}|
        ),
        count: count,
        place: place
      )
    ]

  defp words(nil), do: plain("default", gettext_noop("nothing"), [])
  defp words(true), do: plain("default", gettext_noop("yes"), [])
  defp words(false), do: plain("default", gettext_noop("no"), [])
  defp words(""), do: plain("default", gettext_noop("an empty text"), [])
  defp words(value) when is_binary(value), do: value |> Lines.received_text() |> read() |> clean()
  defp words(value) when is_number(value), do: to_string(value)
  defp words(value) when value == [] or value == %{}, do: words(nil)
  defp words(value) when is_list(value), do: Enum.map_join(value, ", ", &inner/1)

  defp words(%{} = value),
    do: Enum.map_join(value, ", ", fn {name, held} -> "#{clean(name)}: #{inner(held)}" end)

  # Without its tags a text may show a secret they stood in.
  defp read(text) do
    case PageText.words(text) do
      {:read, words} -> Lines.received_text(words)
      :as_written -> text
    end
  end

  defp inner(value) when is_map(value) and value != %{}, do: "(" <> words(value) <> ")"
  defp inner([_one | _more] = value), do: "(" <> words(value) <> ")"
  defp inner(value), do: words(value)

  # Of two long texts that begin alike, the part where they differ, with a little around it: cut at
  # the same place both would read the same.
  defp differing(value, other, place, most) do
    {text, other} = said_apart(value, other)
    alike = :binary.longest_common_prefix([text, other])
    before = whole_letters(text, alike)

    case String.length(before) > @around and
           max(String.length(text), String.length(other)) > most do
      true ->
        left = binary_part(text, byte_size(before), byte_size(text) - byte_size(before))

        plain(
          "default",
          gettext_noop("…{$text} (where the two differ; the whole is in \"{$place}\")"),
          text: String.slice(before, -@around, @around) <> until_alike(left, other, before, most),
          place: place
        )

      false ->
        cut(text, place, most)
    end
  end

  defp said_apart(value, other) when is_binary(value) and is_binary(other) do
    case only_tags_differ?(value, other) do
      true -> {written(value), written(other)}
      false -> {words(value), words(other)}
    end
  end

  defp said_apart(value, other), do: {words(value), words(other)}

  defp written(text), do: text |> Lines.received_text() |> clean()

  # What follows the part they share, up to where they are alike again.
  defp until_alike(left, other, before, most) do
    rest = binary_part(other, byte_size(before), byte_size(other) - byte_size(before))
    same = :binary.longest_common_suffix([left, rest])
    own = left |> whole_letters(byte_size(left) - same) |> String.length()
    shown = min(own + @around, most - @around)

    case String.length(left) > shown do
      true -> String.slice(left, 0, shown) <> "…"
      false -> left
    end
  end

  # The first `size` bytes of `text`, without the half of a letter at their end.
  defp whole_letters(text, size) do
    part = binary_part(text, 0, size)
    if String.valid?(part), do: part, else: whole_letters(text, size - 1)
  end

  defp cut(text, place, most) do
    case String.length(text) - most do
      more when more > 0 ->
        plain(
          "default",
          gettext_noop("{$text}… (cut here, {$count} more letters in \"{$place}\")"),
          text: String.slice(text, 0, most),
          count: more,
          place: place
        )

      _fits ->
        text
    end
  end

  defp hidden(data), do: data |> Lines.received() |> texts()

  defp texts(value) when is_binary(value), do: Lines.received_text(value)
  defp texts(value) when is_list(value), do: Enum.map(value, &texts/1)

  defp texts(value) when is_map(value),
    do: Map.new(value, fn {name, held} -> {name, texts(held)} end)

  defp texts(value), do: value
end
