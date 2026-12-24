# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Handed do
  @moduledoc """
  What a step hands on, as a decision card says it (#308, #310): the card of a "Use a CMS tool"
  step (`MishkaAutomation.StepType.ToolCall`), of a message, an email, a notification and a call to
  a web address, the one of an agent's tools and the one of a call of the MCP hub all read it here. The values are a map, or a list of `{name, value}` in the
  order they are said.

    * `lines/3`: the values in words, one line each: "Title: Autumn news". A person says yes or no
      on them, so each value stands on one line (none can pass for another line of the card), with
      no letter nobody sees, and whatever does not fit says so and names `place`, the card's button
      that opens the whole.
    * `listed/2`: the whole, behind that button, as a list of names and values, a long text with its
      line breaks. A card shows it as text and never runs it.
    * `look/2`: the whole as JSON, for an agent's calls, which are data and no list of values.
    * `seal/1`: a mark of the whole, secrets included, so a step can tell after the yes whether it
      still hands on what the card showed.

  A value under a name that reads like a secret is hidden in the words and in the whole, by the one
  rule of every place that shows a run's data (`MishkaAutomation.Engine.Lines.received/1`, and
  `received_text/1` inside a text). The mark cannot be read back, nor guessed without the server's
  own key.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Shapes

  @most_look 20_000
  @most_lines 8
  @most_value 300
  @first ["title", "name", "label", "subject", "to", "slug", "id", "text", "body"]
  @unseen ~r/[\p{Cc}\p{Zs}\x{200B}\x{200E}\x{200F}\x{2028}-\x{202E}\x{2060}-\x{2069}\x{FEFF}]+/u
  @line_end ~r/\r\n?|[\x{85}\x{2028}\x{2029}]/u
  @unseen_in_line ~r/(?!\n)[\p{Cc}\x{200B}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2060}-\x{2069}\x{FEFF}]/u
  @salt "mishka automation handed "

  @doc """
  The `arguments` of a call in words, a line each: those a person knows a record by first, eight at
  most, each value `most` letters at most. `place` is where the rest is read. An action's own
  arguments may sit under `"input"`, beside the hub's options: both are said.
  """
  @spec lines(term(), String.t(), pos_integer()) :: [String.t()]
  def lines(arguments, place, most \\ @most_value) do
    {shown, rest} = arguments |> arguments() |> Enum.split(@most_lines)

    shown
    |> Enum.map(fn {name, value} -> line(said_name(name), value, place, most) end)
    |> Kernel.++(nothing(shown))
    |> Kernel.++(more(length(rest), place))
  end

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
  def clean(text), do: text |> to_string() |> String.replace(@unseen, " ") |> String.trim()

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
      |> Enum.map_reduce(most, fn {name, value}, left ->
        text = whole(value)

        {%{"name" => said_name(name), "value" => String.slice(text, 0, max(left, 0))},
         left - String.length(text)}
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

  def seal(data, seen),
    do: seal(data) <> "." <> (seen |> Enum.sort() |> Enum.map(&Tuple.to_list/1) |> seal())

  @doc """
  What the card drawn again says first, from the marks `before`, which the person answered, and
  `now` (`seal/2`): that the record changed since, or that the step hands on something else.
  """
  @spec changed(String.t() | nil, String.t() | nil) :: String.t()
  def changed(before, now) do
    with [handed, _seen] <- marks(before),
         [^handed, _seen_now] <- marks(now) do
      plain(
        "default",
        gettext_noop(
          "The record changed since this was asked. What stands here now is how it is now."
        ),
        []
      )
    else
      _handed_other ->
        plain(
          "default",
          gettext_noop("What this step does changed since its card. It asks again."),
          []
        )
    end
  end

  defp marks(mark) when is_binary(mark), do: String.split(mark, ".")
  defp marks(_none), do: []

  # The database reads a whole number written as a float back as a whole number.
  defp numbers(value) when is_float(value) and trunc(value) == value, do: trunc(value)
  defp numbers(value) when is_list(value), do: Enum.map(value, &numbers/1)

  defp numbers(value) when is_map(value),
    do: Map.new(value, fn {name, held} -> {name, numbers(held)} end)

  defp numbers(value), do: value

  defp arguments([{_name, _value} | _more] = pairs) do
    for {name, value} <- pairs,
        {_name, kept} <- %{name => value} |> Lines.received() |> Enum.to_list(),
        do: {name, kept}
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

  @doc "`values` (a map, or its pairs) in the order a card says them: those a person knows a record by first."
  @spec ordered(Enumerable.t({String.t(), term()})) :: [{String.t(), term()}]
  def ordered(values), do: Enum.sort_by(values, &order/1)

  defp order({name, _value}),
    do: {Enum.find_index(@first, &(&1 == name)) || length(@first), name}

  defp said_name(name) do
    name
    |> to_string()
    |> String.replace("_", " ")
    |> clean()
    |> String.slice(0, 60)
    |> String.capitalize()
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
  defp words(value) when is_binary(value), do: value |> Lines.received_text() |> clean()
  defp words(value) when is_number(value), do: to_string(value)
  defp words(value) when value == [] or value == %{}, do: words(nil)
  defp words(value) when is_list(value), do: Enum.map_join(value, ", ", &inner/1)

  defp words(%{} = value),
    do: Enum.map_join(value, ", ", fn {name, held} -> "#{clean(name)}: #{inner(held)}" end)

  defp inner(value) when is_map(value) and value != %{}, do: "(" <> words(value) <> ")"
  defp inner([_one | _more] = value), do: "(" <> words(value) <> ")"
  defp inner(value), do: words(value)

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
