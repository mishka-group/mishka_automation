# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Diff do
  @moduledoc """
  What a page shows of a patch (`MishkaAutomation.Coding.Checks.Patch`): the lines of one file, commit by
  commit, cut to what a person reads on a page. The whole patch is a file to download
  (`MishkaAutomation.Coding.Checks.file/1`).
  """

  alias MishkaAutomation.Coding.Checks.Patch

  @most_lines 400
  @most_letters 500
  @copied 100_000

  @typedoc "One line: what it is, its mark and its text."
  @type line :: %{
          kind: :commit | :hunk | :added | :removed | :same,
          mark: String.t(),
          text: String.t()
        }

  @typedoc "`more` counts the lines left out; `whole` is the patch when it is small enough to copy."
  @type t :: %{lines: [line()], more: non_neg_integer(), whole: String.t() | nil}

  @doc "The change of `path` in the patch `bytes`."
  @spec of(binary(), String.t()) :: t()
  def of(bytes, path) do
    {:ok, patch} = Patch.read(bytes)

    lines =
      for change <- patch.changes, change.path == path, line <- lines(change, patch.subjects) do
        line
      end

    %{
      lines: lines |> Enum.take(@most_lines) |> Enum.map(&short/1),
      more: max(length(lines) - @most_lines, 0),
      whole: if(byte_size(bytes) <= @copied and String.valid?(bytes), do: bytes)
    }
  end

  defp lines(change, subjects) do
    head = %{
      kind: :commit,
      mark: "#{change.commit}/#{length(subjects)}",
      text: Enum.at(subjects, change.commit - 1)
    }

    [head | Enum.map(change.lines, &line/1)]
  end

  defp line("@@ " <> _place = line), do: %{kind: :hunk, mark: "@@", text: line}
  defp line("+" <> text), do: %{kind: :added, mark: "+", text: text}
  defp line("-" <> text), do: %{kind: :removed, mark: "-", text: text}
  defp line(" " <> text), do: %{kind: :same, mark: "", text: text}
  # A new mode, a new name: what git writes above the lines.
  defp line(text), do: %{kind: :hunk, mark: "", text: text}

  defp short(%{text: text} = line) do
    text =
      text
      |> String.replace_invalid()
      |> String.replace(~r/[^\P{C}\t]/u, "")
      |> String.slice(0, @most_letters)

    %{line | text: text}
  end
end
