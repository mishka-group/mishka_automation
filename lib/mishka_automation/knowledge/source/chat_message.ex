# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.ChatMessage do
  @moduledoc """
  The capturing source `chat_message`: one message of a chat, pasted by a person or handed on by
  a bot of the team (`MishkaAutomation.Knowledge.Capture.start/4` is the door a bot, a channel
  plugin or a step calls). Its input is `%{text: text}` and, when the caller knows it, `from:`,
  where it was said, in a line (`"Telegram · Mishka Newsroom"`), kept as the note's source, and
  `at:`, the day it was said (`"2026-12-31"`), today on the site's clock when left out.

  A day a message names by the day it was said ("yesterday") says nothing a week later, so the real
  one stands beside it (`dated/2`), and every note of a chat keeps the day it was said. In a message
  with code or a link, whose words are never touched, the day it was said stands under it instead.
  """
  use MishkaAutomation.Knowledge.Source,
    key: "chat_message",
    label: "Chat message",
    summary: "Keeps one message of a chat, pasted or handed on by a bot.",
    mode: :capture,
    kind: :chat,
    clean: false

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Source.Text
  alias MishkaAutomation.Markdown
  alias MishkaAutomation.SiteClock

  @days %{"yesterday" => -1, "today" => 0, "tonight" => 0, "tomorrow" => 1}
  @said ~r/(?<![\p{L}\p{N}_-])(?:yesterday|today|tonight|tomorrow)(?![\p{L}\p{N}_-]|\s\(\d{4}-)/iu
  @kept [MDEx.Code, MDEx.CodeBlock, MDEx.Link, MDEx.HtmlBlock, MDEx.HtmlInline, MDEx.Image]

  @impl true
  def check(input), do: Text.check(input)

  @impl true
  def fetch(%{text: text} = input, context) do
    on = said_on(input[:at], context)

    {:ok,
     %{
       title: input[:title] || Text.first_line(text),
       text: dated(text, on),
       date: on,
       format: :text,
       source: from(input[:from])
     }}
  end

  @doc """
  `text` with the day beside each word that names it by the day it was said, `on`, or with that day under it when MDEx's tree
  of it holds code, a link or HTML.

      iex> MishkaAutomation.Knowledge.Source.ChatMessage.dated("We ship tomorrow, not today.", ~D[2026-12-31])
      "We ship tomorrow (2027-01-01), not today (2026-12-31)."
  """
  @spec dated(String.t(), Date.t()) :: String.t()
  def dated(text, on) do
    case Regex.match?(@said, text) and Markdown.parse(text) do
      {:ok, tree} -> if Enum.all?(tree, &words?/1), do: beside(text, on), else: under(text, on)
      _none_or_unread -> text
    end
  end

  defp beside(text, on) do
    Regex.replace(@said, text, fn word ->
      word <> " (" <> (on |> Date.add(@days[String.downcase(word)]) |> Date.to_iso8601()) <> ")"
    end)
  end

  defp under(text, on),
    do: text <> "\n\n" <> gettext("Said on {$day}.", day: Date.to_iso8601(on))

  defp words?(%node{}), do: node not in @kept

  defp said_on(at, context) do
    case is_binary(at) && Date.from_iso8601(String.slice(at, 0, 10)) do
      {:ok, on} -> on
      _unknown -> SiteClock.today(context[:site_id])
    end
  end

  defp from(from) when is_binary(from) and from != "", do: String.slice(from, 0, 300)
  defp from(_none), do: gettext("a chat message · pasted")
end
