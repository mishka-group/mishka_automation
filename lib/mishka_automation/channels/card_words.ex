# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.CardWords do
  @moduledoc """
  What a decision card says in a chat (ADR 0096): what is asked, what happens after a yes or an answer, and how its text
  begins, as plain words. A chat is somebody else's service, so each of these is looked at first: one that holds a
  link that leaves the site (`MishkaAutomation.Channels.Reply.leaves?/2`), a key, an email address or a phone number
  (`MishkaAutomation.Knowledge.Enricher.PrivateShapes`) is left out, and the card says that the rest is in the admin.
  What the call would send, the draft as HTML and the proof of a card are never in it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.Reply
  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes
  alias MishkaAutomationWeb.Decisions.Draft
  alias MishkaCmsCore.Localized

  @longest 400
  @most_steps 3

  @doc "The words of the card `wait`; `last` are lines that stand at its end."
  @spec text(MishkaAutomation.Wait.t(), [String.t()]) :: String.t()
  def text(%{decision: decision, site_id: site_id} = wait, last \\ []) do
    title = said(wait.title, site_id) || gettext("A decision")
    asker = asker(wait)

    [_title | more] =
      Enum.uniq([wait.title, decision["prompt"], decision["subject"], decision["body"]])

    parts = [wait.title, asker | more]
    kept = Enum.map(more, &said(&1, site_id))

    [
      "**#{title}**",
      asked_by(said(asker, site_id)),
      kept,
      what_then(wait),
      from(decision, site_id),
      if(decision["veiled"] == true or Enum.any?(parts, &less?(&1, site_id)),
        do: gettext("The rest of it is in the admin.")
      ),
      last
    ]
    |> List.flatten()
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n")
    |> Localized.unmark()
  end

  @doc "`text` as a chat may show it, or nil when it is empty or not for a chat."
  @spec said(String.t() | nil, String.t()) :: String.t() | nil
  def said(text, site_id) when is_binary(text) and text != "" do
    if safe?(text, site_id), do: short(text)
  end

  def said(_nothing, _site_id), do: nil

  @doc "Whether `text` holds nothing that has to stay in the site."
  @spec safe?(String.t(), String.t()) :: boolean()
  def safe?(text, site_id),
    do: not Reply.leaves?(text, site_id) and PrivateShapes.shapes(text) == []

  defp short(text) do
    case Draft.html(text) do
      nil -> cut(text)
      _a_draft -> Draft.opening(text)
    end
  end

  defp cut(text) do
    case String.length(text) > @longest do
      true -> String.slice(text, 0, @longest - 1) <> "…"
      false -> text
    end
  end

  # Whether the chat shows less of `text` than the admin does.
  defp less?(text, site_id) when is_binary(text) and text != "",
    do: said(text, site_id) != text

  defp less?(_nothing, _site_id), do: false

  defp what_then(%{decision: %{"next" => []}} = wait),
    do: when_answered(wait, gettext("no other step runs"))

  defp what_then(%{decision: %{"next" => [_one | _more] = next}} = wait) do
    {first, rest} = Enum.split(next, @most_steps)
    names = Enum.map_join(first, ", ", &(said(&1["text"], wait.site_id) || gettext("a step")))

    case length(rest) do
      0 ->
        when_answered(wait, names)

      count ->
        when_answered(
          wait,
          gettext(
            ".input {$count :number}\n.match $count\none {{{$steps}, and one more step}}\n* {{{$steps}, and {$count} more steps}}",
            steps: names,
            count: count
          )
        )
    end
  end

  defp what_then(_no_run), do: nil

  # A question has no yes: whatever is answered lets the run go on.
  defp when_answered(%{card_class: "ask"}, what),
    do: gettext("After an answer: {$what}.", what: what)

  defp when_answered(_a_yes_or_no, what), do: gettext("After a yes: {$what}.", what: what)

  # The title names an agent by its own word, so what it came with stands under it (`Asked.who/1`).
  defp asker(%{purpose: :hub, decision: %{"veiled" => true}}), do: nil
  defp asker(%{purpose: :hub, decision: decision}), do: Asked.who(decision)
  defp asker(_no_agent), do: nil

  defp asked_by(nil), do: nil
  defp asked_by(who), do: gettext("Asked by {$who}.", who: who)

  defp from(%{"workflow_name" => name, "run_number" => number}, site_id) when is_binary(name) do
    if name = said(name, site_id),
      do: gettext("From {$workflow}, run {$number}", workflow: name, number: to_string(number))
  end

  defp from(_no_run, _site_id), do: nil
end
