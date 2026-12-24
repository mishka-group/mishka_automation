# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Skips do
  @moduledoc """
  The lines of a patch that switch a check off, such as `# sobelow_skip` over a function: a check says which
  they are (`c:MishkaAutomation.Coding.Check.skip?/2`). One that the change adds is something the check
  found, or an agent could pass by hiding a mistake. A person who agrees marks it as known, like any other.

  What stood in the file before does not count, nor one that only moved in its file, nor one a later commit
  took out again.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Check
  alias MishkaAutomation.Coding.Checks.Patch
  alias MishkaAutomation.Plugins

  @doc "The lines of the patch `bytes` that switch each of `checks` off, by its key; a check without any is left out."
  @spec of(binary() | nil, [String.t()]) :: %{String.t() => [Check.found()]}
  def of(bytes, checks) do
    with [_one | _more] = asked <- Enum.flat_map(checks, &asked/1),
         {:ok, %{changes: changes}} <- Patch.read(bytes || "") do
      by_path = Enum.group_by(changes, & &1.path, &numbered(&1.lines))

      for {key, check} <- asked,
          [_one | _more] = found <- [Enum.flat_map(by_path, &added(&1, check))],
          into: %{},
          do: {key, found}
    else
      _nothing_to_read -> %{}
    end
  end

  defp asked(key) do
    with {:ok, check} <- Plugins.fetch(:coding_checks, key),
         true <- function_exported?(check, :skip?, 2),
         do: [{key, check}],
         else: (_none -> [])
  end

  defp added({path, commits}, check) do
    lines = for {_at, _line, text} = one <- Enum.concat(commits), check.skip?(path, text), do: one
    {added, removed} = Enum.split_with(lines, &(elem(&1, 0) == :added))

    for {:added, line, _text} <- Enum.reduce(removed, added, &without/2) do
      %{file: path, line: line, said: said()}
    end
  end

  # Each line that went takes one that came with the same words, the oldest first.
  defp without({:removed, _line, gone}, added) do
    case Enum.find_index(added, fn {_at, _line, text} -> text == gone end) do
      nil -> added
      at -> List.delete_at(added, at)
    end
  end

  defp said,
    do: plain("default", gettext_noop("The change adds a line that switches this check off."), [])

  # Each changed line with its number in the file as that commit left it.
  defp numbered(lines) do
    {numbered, _next} = Enum.flat_map_reduce(lines, 0, &number/2)
    numbered
  end

  defp number("@@ " <> _place = head, _next) do
    [_all, first] = Regex.run(~r/ \+(\d+)/, head)
    {[], String.to_integer(first)}
  end

  defp number("+" <> text, next), do: {[{:added, next, words(text)}], next + 1}
  defp number("-" <> text, next), do: {[{:removed, next, words(text)}], next}
  defp number(_same, next), do: {[], next + 1}

  defp words(text), do: text |> String.replace_invalid() |> String.trim()
end
