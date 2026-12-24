# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Found do
  @moduledoc """
  The places a check of an agent's work named (#340): what its tool printed, read into the file, the line
  and what is wrong there. The lines are text of a stranger's program, and so is what comes of them.
  """

  alias MishkaAutomation.Coding.Check
  alias MishkaAutomation.Plugins

  @most 50

  @doc """
  The places the check `key` named in `lines`, at most #{@most}, each file from the top of the
  repository. `folder` is where the check ran. None when the check cannot say, or its plugin is gone.
  """
  @spec of(String.t(), [String.t()], String.t() | nil) :: [Check.found()]
  def of(key, lines, folder \\ nil) do
    with {:ok, check} <- Plugins.fetch(:coding_checks, key),
         true <- function_exported?(check, :found, 1) do
      lines
      |> check.found()
      |> Enum.take(@most)
      |> Enum.map(&Map.update!(&1, :file, fn file -> from_top(file, folder) end))
    else
      _says_none -> []
    end
  end

  # Some tools name a file by where it lies in the box.
  defp from_top("/work/" <> file, _folder), do: file
  defp from_top("./" <> file, folder), do: from_top(file, folder)
  defp from_top(file, folder) when folder in [nil, "."], do: file
  defp from_top(file, folder), do: Path.join(folder, file)

  @doc """
  The places in `lines` that `pattern` reads by its names: `file`, and when the tool says them `line` and
  `said`.

      iex> MishkaAutomation.Coding.Checks.Found.read(["lib/a.ex:12: Too long.", "1 issue"], ~r/^(?<file>\\S+):(?<line>\\d+): (?<said>.+)$/)
      [%{file: "lib/a.ex", line: 12, said: "Too long."}]
  """
  @spec read([String.t()], Regex.t()) :: [Check.found()]
  def read(lines, pattern) do
    for line <- lines, %{"file" => file} = one <- [Regex.named_captures(pattern, line)] do
      %{file: file, line: number(one["line"]), said: String.trim(one["said"] || "")}
    end
  end

  @doc """
  The places of a tool that says what is wrong on one line, read by `said`, and where on a later one, read
  by `place`.
  """
  @spec read([String.t()], Regex.t(), Regex.t()) :: [Check.found()]
  def read(lines, said, place) do
    {_waits, found} =
      Enum.reduce(lines, {nil, []}, fn line, {waits, found} ->
        case {Regex.named_captures(said, line), read([line], place)} do
          {%{"said" => now}, _place} -> {String.trim(now), found}
          {nil, [one]} when is_binary(waits) -> {nil, [%{one | said: waits} | found]}
          _other -> {waits, found}
        end
      end)

    Enum.reverse(found)
  end

  defp number(text) when text in [nil, ""], do: nil
  defp number(text), do: String.to_integer(text)
end
