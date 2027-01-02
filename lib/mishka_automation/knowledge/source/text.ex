# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.Text do
  @moduledoc """
  The capturing source `text`: a text a person pasted, kept as it is, Markdown read as
  Markdown. Its input is `%{text: text}`; the title is its first line, cut to 80 characters,
  unless the caller names one (`title:`).
  """
  use MishkaAutomation.Knowledge.Source,
    key: "text",
    label: "Pasted text",
    summary: "Keeps a text a person pasted, a paragraph or a whole page.",
    mode: :capture,
    kind: :article,
    words: :ours,
    clean: false

  use Gettext, backend: MishkaCmsCore.Gettext

  @max 200_000

  @impl true
  def check(%{text: text}) when is_binary(text) do
    cond do
      String.trim(text) == "" -> {:error, gettext("There is nothing to save yet.")}
      String.length(text) > @max -> {:error, gettext("A text can be at most 200,000 characters.")}
      true -> :ok
    end
  end

  def check(_input), do: {:error, gettext("There is nothing to save yet.")}

  @impl true
  def fetch(%{text: text} = input, _context),
    do:
      {:ok,
       %{
         title: input[:title] || first_line(text),
         text: text,
         format: :markdown,
         source: gettext("pasted text")
       }}

  @doc """
  The first line of `text` with words in it, its Markdown marks left out. A line longer than 80
  characters is cut after its last whole word that fits, with "…".

      iex> MishkaAutomation.Knowledge.Source.Text.first_line("\\n# Refunds\\nThey take 14 days.")
      "Refunds"

      iex> MishkaAutomation.Knowledge.Source.Text.first_line(String.duplicate("word ", 20))
      "word word word word word word word word word word word word word word word word…"
  """
  @spec first_line(String.t()) :: String.t()
  def first_line(text) do
    text
    |> String.split(~r/\R/u)
    |> Enum.map(&(&1 |> String.replace(~r/^[\s#>*\-]+/u, "") |> String.trim()))
    |> Enum.find("", &(&1 != ""))
    |> cut(80)
  end

  defp cut(line, most) do
    case String.length(line) > most do
      false ->
        line

      true ->
        line
        |> String.slice(0, most)
        |> String.replace(~r/\s+\S*$/u, "")
        |> String.trim_trailing(",.;:")
        |> Kernel.<>("…")
    end
  end
end
