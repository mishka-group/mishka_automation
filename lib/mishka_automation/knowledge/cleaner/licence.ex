# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Cleaner.Licence do
  @moduledoc """
  The core cleaner `licence`: leaves out a paragraph that is only a copyright or licence line, and a code block that is only
  the licence comment of a source file. Such a comment at the top of more code stays, and so does a text about copyright.
  """
  use MishkaAutomation.Knowledge.Cleaner,
    key: "licence",
    label: "Licence lines",
    summary: "Leaves out a copyright line and a file's licence comment."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Html

  @longest 400
  @line ~r/\A\W*(?:©|\(c\)\s|copyright\s*(?:©|\(c\)|\d{4})|SPDX-|all rights reserved\W*\z|licensed under (?:the )?(?:MIT|Apache|BSD|GPL|MPL|CC)\b)/iu
  @comment ~r/\A\s*(?:#|\/\/|\/?\*|--|;|%)/u
  @named ~r/SPDX-|copyright|licensed under/iu

  @impl true
  def clean(blocks, _context) do
    {dropped, kept} = Enum.split_with(blocks, &licence?/1)

    {:ok, kept,
     Enum.map(dropped, &%{block: &1, why: gettext_noop("A licence or copyright line")})}
  end

  defp licence?(%{type: :paragraph, text: text}),
    do: String.length(text) <= @longest and Regex.match?(@line, text)

  defp licence?(%{type: :code, text: text}),
    do: Regex.match?(@named, text) and (comments?(text) or markup_comments?(text))

  defp licence?(_block), do: false

  defp comments?(text) do
    text
    |> String.split(~r/\R/u, trim: true)
    |> Enum.all?(&(String.trim(&1) == "" or Regex.match?(@comment, &1)))
  end

  defp markup_comments?(text) do
    case Html.fragment(text) do
      {:ok, page} -> page |> LazyHTML.to_tree() |> Enum.all?(&comment?/1)
      {:error, _not_read} -> false
    end
  end

  defp comment?({:comment, _text}), do: true
  defp comment?(text) when is_binary(text), do: String.trim(text) == ""
  defp comment?(_element), do: false
end
