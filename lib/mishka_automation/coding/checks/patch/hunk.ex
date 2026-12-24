# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Patch.Hunk do
  @moduledoc """
  The changed lines of one file in a patch. Each hunk says how many lines it holds, and exactly so
  many are read, so a line of the code is never taken for a line of the patch.
  """

  @head ~r/\A@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@/

  @type counted :: %{
          added: non_neg_integer(),
          removed: non_neg_integer(),
          lines: [String.t()]
        }

  @doc "Every hunk at the start of `lines`, counted, and what stands after them."
  @spec all([String.t()]) :: {:ok, counted(), [String.t()]} | {:error, :form}
  def all(lines), do: hunks(lines, %{added: 0, removed: 0, lines: []})

  defp hunks(["@@ " <> _more = head | rest], counted) do
    with [_whole | sizes] <- Regex.run(@head, head),
         {:ok, counted, rest} <- lines(rest, size(sizes, 0), size(sizes, 1), keep(counted, head)) do
      hunks(rest, counted)
    else
      _other -> {:error, :form}
    end
  end

  defp hunks(["\\ " <> _no_newline | rest], counted), do: hunks(rest, counted)
  defp hunks(rest, counted), do: {:ok, Map.update!(counted, :lines, &Enum.reverse/1), rest}

  # A size that is left out is one line.
  defp size(sizes, at) do
    case Enum.at(sizes, at) do
      size when size in [nil, ""] -> 1
      size -> String.to_integer(size)
    end
  end

  defp keep(counted, line), do: Map.update!(counted, :lines, &[line | &1])

  defp lines(rest, 0, 0, counted), do: {:ok, counted, rest}

  defp lines(["+" <> _more = line | rest], old, new, counted) when new > 0,
    do: lines(rest, old, new - 1, counted |> keep(line) |> Map.update!(:added, &(&1 + 1)))

  defp lines(["-" <> _more = line | rest], old, new, counted) when old > 0,
    do: lines(rest, old - 1, new, counted |> keep(line) |> Map.update!(:removed, &(&1 + 1)))

  defp lines(["\\ " <> _no_newline | rest], old, new, counted), do: lines(rest, old, new, counted)

  defp lines([" " <> _more = line | rest], old, new, counted) when old > 0 and new > 0,
    do: lines(rest, old - 1, new - 1, keep(counted, line))

  defp lines(["" | [_one | _more] = rest], old, new, counted) when old > 0 and new > 0,
    do: lines(rest, old - 1, new - 1, keep(counted, " "))

  defp lines(_other, _old, _new, _counted), do: {:error, :form}

  @doc "What stands after a binary change, whose bytes are letters nobody reads."
  @spec binary([String.t()]) :: {:ok, [String.t()]} | {:error, :form}
  def binary([line | rest]) do
    case Regex.match?(~r/\A(?:literal|delta) \d+\z/, line) do
      true -> rest |> Enum.drop_while(&letters?/1) |> block()
      false -> {:error, :form}
    end
  end

  def binary([]), do: {:error, :form}

  defp block(["" | ["literal " <> _size | _rest] = lines]), do: binary(lines)
  defp block(["" | ["delta " <> _size | _rest] = lines]), do: binary(lines)
  defp block(["" | rest]), do: {:ok, rest}
  defp block(_other), do: {:error, :form}

  # Eighty-five letters stand for the bytes, the first of a line for how many there are.
  defp letters?(line), do: Regex.match?(~r/\A[A-Za-z][0-9A-Za-z!#$%&()*+;<=>?@^_`{|}~-]+\z/, line)
end
