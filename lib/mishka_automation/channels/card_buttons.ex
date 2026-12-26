# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.CardButtons do
  @moduledoc """
  The buttons of a decision card in a chat, and the answer each stands for (ADR 0096).

  | Card | Buttons |
  |---|---|
  | an approval, a public change, an outside action | Approve; Reject and, where the card may be sent back, Ask for changes, which both want words |
  | a question of one field with at most 8 choices, or of yes and no | one for each choice; Reject |
  | a question of one other field | Answer, which wants words; Reject |
  | a risky action, one with a risk class, a form of more fields, a request for a higher level or cap, an agent's call through the MCP hub, an extension's | none: the admin alone answers it |

  A button's action is `c:<code>:<word>`; what the words are is decided here alone.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.CardWords
  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Schema

  @steps [:step, :level_gate, :review]
  @approvals ~w(approval pub out)
  @most_choices 8
  @label 64
  @longest_words 2_000
  @by_choice ~w(select boolean)
  @by_words ~w(string text integer float date datetime)

  @typedoc "One button: its word, what stands on it, how it looks, and the words it wants."
  @type choice :: %{
          word: String.t(),
          label: String.t(),
          tone: :yes | :no | :plain,
          asks: MishkaAutomation.Channels.Message.asks() | nil
        }

  @doc "The buttons the card `wait` may be answered with, none when only the admin answers it."
  @spec choices(MishkaAutomation.Wait.t()) :: [choice()]
  def choices(%{purpose: purpose, risk_class: nil, card_class: class, decision: decision} = wait)
      when purpose in @steps do
    case {class, fields(decision)} do
      {class, []} when class in @approvals -> [yes(), no() | changes(decision)]
      {"ask", [field]} -> answers(field, wait.site_id)
      _in_the_admin -> []
    end
  end

  def choices(_card), do: []

  defp fields(%{"form" => %{"fields" => fields}}) when is_list(fields), do: fields
  defp fields(_no_form), do: []

  defp yes, do: %{word: "yes", label: gettext("Approve"), tone: :yes, asks: nil}
  defp no, do: %{word: "no", label: gettext("Reject"), tone: :no, asks: :why}

  defp changes(%{"may_send_back" => true, "back_to" => [_first | _more]}),
    do: [%{word: "chg", label: gettext("Ask for changes"), tone: :plain, asks: :change}]

  defp changes(_may_not), do: []

  defp answers(%{"type" => type} = field, site_id) when type in @by_choice do
    offered = offered(field)

    fits? =
      length(offered) in 1..@most_choices and
        Enum.all?(offered, fn {label, _value} -> CardWords.safe?(label, site_id) end)

    if fits?, do: picks(offered), else: []
  end

  defp answers(%{"type" => type}, _site_id) when type in @by_words,
    do: [%{word: "say", label: gettext("Answer"), tone: :plain, asks: :answer}, no()]

  defp answers(_another, _site_id), do: []

  defp picks(offered) do
    for {{label, _value}, place} <- Enum.with_index(offered) do
      %{word: "o#{place}", label: String.slice(label, 0, @label), tone: :plain, asks: nil}
    end ++ [no()]
  end

  defp offered(%{"type" => "boolean"}), do: [{gettext("Yes"), true}, {gettext("No"), false}]

  defp offered(%{"options" => options}) when is_list(options) do
    Enum.map(options, fn
      %{"value" => value} = option -> {to_string(option["label"] || value), value}
      value -> {to_string(value), value}
    end)
  end

  defp offered(_none), do: []

  @doc """
  What the button `word` answers the card `wait` with, `words` being what was typed: the answer as the wait's
  own `:answer` takes it, or a sentence about what is wrong with the words.
  """
  @spec answer(MishkaAutomation.Wait.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, String.t()}
  def answer(_wait, _word, words) when byte_size(words) > 4 * @longest_words, do: too_long()

  def answer(wait, word, words) do
    case String.length(words) > @longest_words do
      true -> too_long()
      false -> given(word, wait, words)
    end
  end

  defp too_long,
    do: {:error, gettext("This is too long. At most {$count} letters.", count: @longest_words)}

  defp given("yes", _wait, _words), do: {:ok, %{"answer" => "approved"}}

  defp given("no", wait, words),
    do: {:ok, %{"answer" => "rejected", "note" => words, "lesson" => Card.lesson?(wait)}}

  defp given("chg", %{decision: %{"back_to" => [%{"id" => step} | _more]}} = wait, words),
    do:
      {:ok,
       %{
         "answer" => "changes",
         "note" => words,
         "back_to" => step,
         "lesson" => Card.lesson?(wait)
       }}

  defp given("say", %{decision: decision}, words), do: filled(decision, words)

  defp given("o" <> place, %{decision: decision}, _words) do
    [field] = fields(decision)
    {_label, value} = field |> offered() |> Enum.at(String.to_integer(place))
    filled(decision, value)
  end

  # The form of the card checks it, as it does in the admin.
  defp filled(%{"form" => form} = decision, value) do
    [%{"name" => name}] = fields(decision)
    {:ok, shape} = Schema.builder(form)

    case Schema.cast(shape, %{name => value}) do
      {:ok, answer} -> {:ok, %{"answer" => answer}}
      {:error, [%{message: message} | _more]} -> {:error, message}
    end
  end

  @doc "What a person is asked who pressed a button that wants words."
  @spec asked(MishkaAutomation.Wait.t(), choice()) :: String.t()
  def asked(_wait, %{asks: :why}),
    do: gettext("Why? Answer this message with the reason. The workflow learns from it.")

  def asked(%{decision: %{"back_to" => [%{"name" => step} | _more]}} = wait, %{asks: :change}) do
    case CardWords.said(step, wait.site_id) do
      nil ->
        gettext("What should change? Answer this message.")

      step ->
        gettext("What should change? Answer this message. It goes back to {$step}.", step: step)
    end
  end

  def asked(%{decision: decision} = wait, %{asks: :answer}) do
    [field] = fields(decision)

    [
      CardWords.said(field["label"], wait.site_id),
      CardWords.said(field["help"], wait.site_id),
      gettext("Answer this message.")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end
end
