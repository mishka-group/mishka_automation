# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Clean.Names do
  @moduledoc """
  Writes `[name]` where one of the run's people stood in a text an eval example is made of (#331): who
  started the run and who answered its cards, by their whole name and by each part of it of three
  letters or more. Other names stay, since no rule can tell a name from a word; the person who reads
  the text before it is kept takes those out.
  """

  use MishkaAutomation.Evals.Cleaner,
    key: "eval.names",
    label: "Names of the run's people",
    summary: "Writes [name] where one of the run's people was named."

  @least 3

  @impl true
  def clean(text, context) do
    case names(context[:people] || []) do
      [] ->
        {:ok, text}

      names ->
        one_of = Enum.map_join(names, "|", &Regex.escape/1)
        {:ok, String.replace(text, ~r/(?<!\w)(?:#{one_of})(?!\w)/iu, "[name]")}
    end
  end

  # The longest first, so a whole name is one word and not two.
  defp names(people) do
    people
    |> Enum.flat_map(&[String.trim(&1) | String.split(&1)])
    |> Enum.filter(&(String.length(&1) >= @least))
    |> Enum.uniq()
    |> Enum.sort_by(&(-String.length(&1)))
  end
end
