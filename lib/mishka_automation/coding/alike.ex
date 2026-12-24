# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Alike do
  @moduledoc """
  Whether two pieces of work are about the same thing, by the words of their titles, so nobody builds
  one twice (#40). It asks no model: a title is only compared, whoever wrote it.

  Two titles are alike when they share at least two words, and the shared ones are at least half of the
  words of both; two short ones when they hold the same words. Small words, and what a commit's title
  begins with (`fix:`), do not count.
  """

  @typedoc "A piece of work: an issue, a pull request with the issues it `closes`, or a coding task."
  @type work :: %{
          kind: :issue | :pull_request | :task,
          number: pos_integer() | nil,
          title: String.t(),
          url: String.t(),
          closes: [pos_integer()]
        }

  @small ~w(a an and are as at be by can do does for from has have in into is it its no not of on or
            that the this to was when with bug chore docs feat fix fixed fixes issue)

  @doc """
  The pieces of `work` that are about what `title` says, the closest first. `number` is the issue it
  is about, when there is one: the issue itself is left out, and a task or a pull request for it is
  found whatever its title.
  """
  @spec among([work()], String.t(), pos_integer() | nil) :: [work()]
  def among(work, title, number \\ nil) do
    wanted = words(title)

    work
    |> Enum.reject(&itself?(&1, number))
    |> Enum.map(&{if(for?(&1, number), do: 2.0, else: near(words(&1.title), wanted)), &1})
    |> Enum.filter(fn {near, _work} -> near >= 0.5 end)
    |> Enum.sort_by(&elem(&1, 0), :desc)
    |> Enum.map(&elem(&1, 1))
  end

  defp itself?(_work, nil), do: false
  defp itself?(%{kind: :task}, _number), do: false
  defp itself?(%{number: number}, number), do: true
  defp itself?(_work, _number), do: false

  defp for?(_work, nil), do: false
  defp for?(%{kind: :task, number: number}, number), do: true
  defp for?(%{closes: closes}, number), do: number in closes

  defp near(one, other) do
    case {MapSet.size(MapSet.intersection(one, other)), MapSet.equal?(one, other)} do
      {0, _equal} -> 0.0
      {_shared, true} -> 1.0
      {1, false} -> 0.0
      {shared, false} -> 2 * shared / (MapSet.size(one) + MapSet.size(other))
    end
  end

  @doc """
  The words of a title that say what it is about.

      iex> MishkaAutomation.Coding.Alike.words("fix(cart): the Cart loses its lines") |> Enum.sort()
      ["cart", "lines", "loses"]
  """
  @spec words(String.t()) :: MapSet.t(String.t())
  def words(title) do
    title
    |> String.slice(0, 300)
    |> String.downcase()
    |> String.split(~r/[^\p{L}\p{M}\p{N}]+/u, trim: true)
    |> Enum.reject(&(&1 in @small or String.length(&1) < 2))
    |> MapSet.new()
  end
end
