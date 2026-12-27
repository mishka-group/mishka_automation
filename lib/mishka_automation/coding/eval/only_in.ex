# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Eval.OnlyIn do
  @moduledoc """
  The check "It changed only what it may" (`coding.only_in`) of a case for a coding agent
  (`MishkaAutomation.Coding.Eval.Subject`): every file its last commits touch is one that `paths` names.

  A path is one of the repository: a file (`lib/feed.ex`), a folder with all in it (`test` or `test/`), or a
  pattern, where `*` stands for any letters of one name and `**` for any folders, or none (`lib/**/*_test.exs`).
  Work that was never handed in changed nothing, so it is skipped.
  """

  use MishkaAutomation.Evals.Grader,
    key: "coding.only_in",
    label: "It changed only what it may",
    summary: "Every file the agent changed is one the case names.",
    settings: MishkaAutomation.Coding.Eval.OnlyIn.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Verdict

  @shown 5

  defmodule Options do
    @moduledoc "The `paths` an agent may change."
    use GuardedStruct

    guardedstruct do
      field :paths, list(String.t()),
        enforce: true,
        derives: "validate(list, not_empty, max_len=50, each=[string, not_empty, max_len=300])"
    end
  end

  @impl true
  def expects(%{paths: paths}),
    do: gettext("It changes nothing outside {$paths}.", paths: Enum.join(paths, ", "))

  @impl true
  def grade(%{data: %{"files" => files}}, %{paths: paths}, _context) when is_list(files) do
    changed = Enum.map(files, & &1["path"])
    outside = Enum.reject(changed, fn file -> Enum.any?(paths, &within?(file, &1)) end)
    opts = [measure: length(outside), evidence: %{outside: outside, may: paths}]

    case outside do
      [] ->
        Verdict.pass(
          gettext(
            ".input {$count :number}\n.match $count\none {{It changed 1 file, one it may.}}\n* {{It changed {$count} files, all of them ones it may.}}",
            count: length(changed)
          ),
          opts
        )

      _some ->
        Verdict.fail(gettext("It also changed {$files}.", files: named(outside)), opts)
    end
  end

  def grade(_nothing_handed_in, _options, _context),
    do: Verdict.skipped(gettext("Nothing was handed in."))

  defp named(files) do
    {shown, more} = Enum.split(files, @shown)
    Enum.join(shown ++ if(more == [], do: [], else: ["…"]), ", ")
  end

  @doc """
  Whether `file` is one that `path` names.

      iex> alias MishkaAutomation.Coding.Eval.OnlyIn
      iex> for path <- ["lib", "lib/", "lib/**", "lib/*/feed.ex", "lib/blog/feed.ex"], do: OnlyIn.within?("lib/blog/feed.ex", path)
      [true, true, true, true, true]
      iex> for path <- ["**/feed.ex", "**", "l*/**/f*.e*x"], do: OnlyIn.within?("lib/blog/feed.ex", path)
      [true, true, true]
      iex> for path <- ["li", "lib/*", "lib/blog/feed", "test", "**/*.exs"], do: OnlyIn.within?("lib/blog/feed.ex", path)
      [false, false, false, false, false]
  """
  @spec within?(String.t(), String.t()) :: boolean()
  def within?(file, path) do
    path = String.trim_trailing(path, "/")

    if String.contains?(path, "*"),
      do: fits?(String.split(file, "/"), String.split(path, "/"), "**", &named?/2),
      else: file == path or String.starts_with?(file, path <> "/")
  end

  defp named?(name, pattern),
    do: fits?(String.graphemes(name), String.graphemes(pattern), "*", &(&1 == &2))

  # What is left of `given` after each part of `pattern`, the longest first. So a pattern with many stars takes no
  # longer than its length times that of `given`, which a regular expression doesn't promise.
  defp fits?(given, pattern, any, same?) do
    pattern
    |> Enum.reduce([given], fn
      ^any, left -> left |> Enum.take(1) |> Enum.flat_map(&tails/1)
      part, left -> for [next | rest] <- left, same?.(next, part), do: rest
    end)
    |> Enum.member?([])
  end

  defp tails([]), do: [[]]
  defp tails([_first | rest] = all), do: [all | tails(rest)]
end
