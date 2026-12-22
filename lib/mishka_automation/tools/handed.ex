# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Handed do
  @moduledoc """
  What a call hands its tool, as a decision card says it (#308): the card of a "Use a CMS tool"
  step (`MishkaAutomation.StepType.ToolCall`) and the one of an agent's tools both read it here.

    * `lines/3`: the values in words, one line each: "Title: Autumn news". A person says yes or no
      on them, so each value stands on one line (none can pass for another line of the card), with
      no letter nobody sees, and whatever does not fit says so and names `place`, the card's button
      that opens the whole.
    * `look/2`: the whole, behind that button, as JSON a card shows as text and never runs.
    * `seal/1`: a mark of the whole, secrets included, so a step can tell after the yes whether it
      still hands on what the card showed.

  A value under a name that reads like a secret is hidden in the words and in the JSON, by the one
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
  The card's `look` with the whole of `data`: its button says `place`. JSON longer than a card
  keeps is cut, and says so.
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

  # The database reads a whole number written as a float back as a whole number.
  defp numbers(value) when is_float(value) and trunc(value) == value, do: trunc(value)
  defp numbers(value) when is_list(value), do: Enum.map(value, &numbers/1)

  defp numbers(value) when is_map(value),
    do: Map.new(value, fn {name, held} -> {name, numbers(held)} end)

  defp numbers(value), do: value

  defp arguments(%{} = arguments) do
    {input, options} = arguments |> Lines.received() |> Map.pop("input", %{})

    own =
      case input do
        %{} -> Enum.to_list(input)
        other -> [{"input", other}]
      end

    Enum.sort_by(own, &order/1) ++ Enum.sort_by(options, &order/1)
  end

  defp arguments(nil), do: []
  defp arguments(other), do: [{"input", Lines.received(other)}]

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
