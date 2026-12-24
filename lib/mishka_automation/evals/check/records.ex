# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Records do
  @moduledoc """
  The records of a value a check reads one by one: a step that reads the CMS hands on many
  (`"records"`), and each has findings of its own. A place a check names carries its record
  (`"record"`, `mark/2`), so what is wrong with an old post is told from what is wrong with a new one
  (`MishkaAutomation.Evals.Findings`).
  """

  @typedoc "One record: its id, nil for a value that is no list of records, and what it holds."
  @type one :: {String.t() | nil, term()}

  @doc """
  The records `value` holds, or the value itself.

      iex> MishkaAutomation.Evals.Check.Records.each(%{"records" => [%{"id" => "a", "title" => "Tea"}]})
      [{"a", %{"id" => "a", "title" => "Tea"}}]
      iex> MishkaAutomation.Evals.Check.Records.each("Tea")
      [{nil, "Tea"}]
  """
  @spec each(term()) :: [one()]
  def each(%{"records" => [_one | _more] = records}), do: Enum.map(records, &one/1)
  def each([%{"id" => _id} | _more] = records), do: Enum.map(records, &one/1)
  def each(value), do: [{nil, value}]

  defp one(%{"id" => id} = record) when is_binary(id), do: {id, record}
  defp one(record), do: {nil, record}

  @doc "The place `problem` with the record it is in, when it is in one."
  @spec mark(map(), String.t() | nil) :: map()
  def mark(problem, nil), do: problem
  def mark(problem, id), do: Map.put(problem, "record", id)
end
