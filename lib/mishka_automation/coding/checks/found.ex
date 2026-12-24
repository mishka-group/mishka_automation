# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Found do
  @moduledoc """
  The places a check of an agent's work named (#340): what its tool printed, read into the file, the line
  and what is wrong there. The lines are text of a stranger's program, and so is what comes of them.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Check
  alias MishkaAutomation.Evals.Verdict
  alias MishkaAutomation.Plugins

  @most 50

  @doc "How many places are read of one check: with that many, there may be more."
  @spec most() :: pos_integer()
  def most, do: @most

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

  @doc """
  All the places of a check in a round's results: what its tool printed, and the lines the change adds to
  switch it off. A check that passed found nothing.
  """
  @spec in_result(map(), String.t() | nil) :: [Check.found()]
  def in_result(%{"state" => "passed"}, _folder), do: []

  def in_result(%{"key" => key} = one, folder) do
    skips =
      for %{"file" => file, "line" => line, "said" => said} <- one["skips"] || [],
          do: %{file: file, line: line, said: said}

    Enum.take(skips ++ of(key, one["lines"] || [], folder), @most)
  end

  ## As findings

  @doc "The file `path` of `repository` as a record a finding is about."
  @spec record(String.t(), String.t()) :: String.t()
  def record(repository, path), do: "#{repository}:#{path}"

  @doc """
  Where a place is, in one word.

      iex> MishkaAutomation.Coding.Checks.Found.place(%{file: "lib/a.ex", line: 12, said: "Too long."})
      "lib/a.ex:12"
      iex> MishkaAutomation.Coding.Checks.Found.place(%{file: "lib/a.ex", line: nil, said: ""})
      "lib/a.ex"
  """
  @spec place(Check.found()) :: String.t()
  def place(%{file: file, line: nil}), do: file
  def place(%{file: file, line: line}), do: "#{file}:#{line}"

  @doc "What is wrong there: a tool that only names the file says no more than that."
  @spec said(Check.found()) :: String.t()
  def said(%{said: said}) when said in [nil, ""],
    do: plain("default", gettext_noop("It does not pass."), [])

  def said(%{said: said}), do: said

  @doc """
  What a check of a round said of the work, as an answer (`MishkaAutomation.Evals.Verdict`): `one` is
  the check in the step's evidence, `settings` are the step's.
  """
  @spec answer(map(), map()) :: map()
  def answer(%{"state" => state} = one, settings) do
    seconds = one["seconds"] || 0
    state |> answered(one, settings) |> Map.put(:ms, seconds * 1000)
  end

  defp answered("passed", one, _settings),
    do:
      Verdict.pass(
        one["why"] ||
          plain("default", gettext_noop("It passed in {$seconds} seconds."),
            seconds: one["seconds"] || 0
          )
      )

  defp answered("failed", %{"found" => [_one | _more] = found}, settings) do
    problems =
      for %{"file" => file} = one <- found do
        place = %{file: file, line: one["line"], said: one["said"]}

        %{
          "said" => said(place),
          "where" => place(place),
          "record" => record(settings["repository"], file)
        }
      end

    found
    |> problems_in()
    |> Verdict.fail(evidence: %{"problems" => problems}, measure: length(found))
  end

  defp answered("failed", one, _settings),
    do: Verdict.fail(one["why"] || plain("default", gettext_noop("It failed."), []))

  defp answered(_none, one, _settings),
    do: Verdict.no_result(one["why"] || plain("default", gettext_noop("It said nothing."), []))

  defp problems_in(found) do
    {files, more} = found |> Enum.map(& &1["file"]) |> Enum.uniq() |> Enum.split(3)

    plain(
      "default",
      gettext_noop(
        ".input {$count :number}\n.match $count\none {{It found one problem, in {$files}.}}\n* {{It found {$count} problems, in {$files}.}}"
      ),
      count: length(found),
      files: Enum.join(files ++ if(more == [], do: [], else: ["…"]), ", ")
    )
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
