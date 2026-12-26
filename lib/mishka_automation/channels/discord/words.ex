# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Words do
  @moduledoc """
  A text as Discord's Markdown (`MishkaAutomation.Channels.Marks`): the five marks written its way,
  and every sign it would read itself escaped, so what a person or a model wrote is shown as it was
  written. An address in a text stays as it is, since Discord makes a link of it.

  Whom a text calls is not decided here: every message says that it calls nobody
  (`allowed_mentions`).
  """

  alias MishkaAutomation.Channels.Marks

  @address ~r{https?://[^\s<>]+}u
  @signs ~r/([\\*_~`|\[\]<>])/
  @heading ~r/^(\s*)(-?#)/m
  # A longer address is left out of a message, and its words stay.
  @longest_url 1_800

  @doc "One mark as Discord reads it."
  @spec mark(Marks.mark()) :: String.t()
  def mark({:plain, text}), do: escape(text)
  def mark({:bold, text}), do: "**#{escape(text)}**"
  def mark({:italic, text}), do: "_#{escape(text)}_"
  def mark({:code, text}), do: "`#{text}`"

  def mark({:link, words, url}) when byte_size(url) <= @longest_url,
    do: "[#{escape(words)}](#{address(url)})"

  def mark({:link, words, _too_long}), do: escape(words)

  @doc "How many letters `mark/1` writes beside the words of a mark."
  @spec beside(Marks.mark()) :: non_neg_integer()
  def beside({:plain, _text}), do: 0
  def beside({:bold, _text}), do: 4

  def beside({:link, _words, url}) when byte_size(url) <= @longest_url,
    do: 4 + String.length(address(url))

  def beside(_code_or_italic), do: 2

  @doc "How many letters `text` has once it is escaped, as Discord counts them."
  @spec size(String.t()) :: non_neg_integer()
  def size(text), do: text |> escape() |> String.to_charlist() |> length()

  @doc "`text` with every sign that Discord reads itself escaped."
  @spec escape(String.t()) :: String.t()
  def escape(text) do
    # What stands between two addresses is every second part, from the first.
    @address
    |> Regex.split(text, include_captures: true)
    |> Enum.map_every(2, &signs/1)
    |> Enum.join()
  end

  defp signs(part) do
    @signs
    |> Regex.replace(part, "\\\\\\1")
    |> then(&Regex.replace(@heading, &1, "\\1\\\\\\2"))
  end

  defp address(url) do
    url
    |> String.replace("(", "%28")
    |> String.replace(")", "%29")
    |> String.replace("<", "%3C")
    |> String.replace(">", "%3E")
  end
end
