# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.CardWords do
  @moduledoc """
  What a decision card says in a chat (ADR 0096): what is asked, what happens after a yes, and how its text
  begins, as plain words. A chat is somebody else's service, so each of these is looked at first: one that holds a
  link that leaves the site (`MishkaAutomation.Channels.Reply.leaves?/2`), a key, an email address or a phone number
  (`MishkaAutomation.Knowledge.Enricher.PrivateShapes`) is left out, and the card says that the rest is in the admin.
  What the call would send, the draft as HTML and the proof of a card are never in it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.Reply
  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes
  alias MishkaAutomationWeb.Decisions.Draft
  alias MishkaCmsCore.Localized

  @longest 400
  @most_steps 3

  @doc "The words of the card `wait`; `last` are lines that stand at its end."
  @spec text(MishkaAutomation.Wait.t(), [String.t()]) :: String.t()
  def text(%{decision: decision, site_id: site_id} = wait, last \\ []) do
    title = said(wait.title, site_id) || gettext("A decision")
    parts = Enum.uniq([wait.title, decision["prompt"], decision["subject"], decision["body"]])
    [_title | more] = parts
    kept = Enum.map(more, &said(&1, site_id))

    [
      "**#{title}**",
      kept,
      after_a_yes(decision, site_id),
      from(decision, site_id),
      if(Enum.any?(parts, &less?(&1, site_id)), do: gettext("The rest of it is in the admin.")),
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

  defp after_a_yes(%{"next" => []}, _site_id), do: gettext("After a yes: no other step runs.")

  defp after_a_yes(%{"next" => [_one | _more] = next}, site_id) do
    {first, rest} = Enum.split(next, @most_steps)
    names = Enum.map_join(first, ", ", &(said(&1["text"], site_id) || gettext("a step")))

    case length(rest) do
      0 ->
        gettext("After a yes: {$steps}.", steps: names)

      count ->
        gettext(
          ".input {$count :number}\n.match $count\none {{After a yes: {$steps}, and one more step.}}\n* {{After a yes: {$steps}, and {$count} more steps.}}",
          steps: names,
          count: count
        )
    end
  end

  defp after_a_yes(_no_run, _site_id), do: nil

  defp from(%{"workflow_name" => name, "run_number" => number}, site_id) when is_binary(name) do
    if name = said(name, site_id),
      do: gettext("From {$workflow}, run {$number}", workflow: name, number: to_string(number))
  end

  defp from(_no_run, _site_id), do: nil
end
