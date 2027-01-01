# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.TrustRule do
  @moduledoc """
  The own rule of a workflow (`MishkaAutomation.Workflow`'s `trust_rule`): the four numbers it goes by in
  place of its site's (`MishkaAutomation.Workflow.Trust.rule_of/1`), always all four together. Each has the
  range the site's own setting has (`MishkaAutomation.Workflow.Trust.settings/0`), for everyone.

  | Number | Range | What it says |
  |---|---|---|
  | `runs` | 5 to 500 | runs at its level before it may ask to go up |
  | `in_a_row` | 1 to `runs` | of them, the last ones that must finish well in a row |
  | `drop_after` | 1 to 20 | failed runs in a row that drop it one level |
  | `drop_checks` | 1 to 20 | runs in a row its checks held that drop it one level |
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  @numbers [:runs, :in_a_row, :drop_after, :drop_checks]
  @ranges %{runs: 5..500, in_a_row: 1..500, drop_after: 1..20, drop_checks: 1..20}

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :runs, integer(), enforce: true, derives: "validate(integer, min_len=5, max_len=500)"

    field :in_a_row, integer(),
      enforce: true,
      derives: "validate(integer, min_len=1, max_len=500)"

    field :drop_after, integer(),
      enforce: true,
      derives: "validate(integer, min_len=1, max_len=20)"

    field :drop_checks, integer(),
      enforce: true,
      derives: "validate(integer, min_len=1, max_len=20)"
  end

  @doc "The four numbers of an own rule, by the names `MishkaAutomation.Workflow.Trust.rule/1` has for them."
  @spec numbers() :: [atom()]
  def numbers, do: @numbers

  @doc "The least and the most of the number `name`, for everyone."
  @spec range(atom()) :: Range.t()
  def range(name), do: Map.fetch!(@ranges, name)

  @doc "Why a rule, a workflow's own or its site's, is refused that asks for more runs in a row than runs."
  @spec row_over_runs() :: String.t()
  def row_over_runs, do: gettext("The runs in a row cannot be more than the runs.")

  @doc false
  def check(%{runs: runs, in_a_row: in_a_row}) when in_a_row > runs,
    do: {:error, %{field: :in_a_row, action: :main_validator, message: row_over_runs()}}

  def check(rule), do: {:ok, rule}

  @doc """
  `rule` (the four numbers, by name) as a workflow keeps it, or the sentence of what is wrong with it:

      iex> MishkaAutomation.Workflow.TrustRule.kept(%{runs: 8, in_a_row: 8, drop_after: 1, drop_checks: 3})
      {:ok, %{"runs" => 8, "in_a_row" => 8, "drop_after" => 1, "drop_checks" => 3}}
  """
  @spec kept(map()) :: {:ok, map()} | {:error, String.t()}
  def kept(rule) do
    case builder(rule) do
      {:ok, built} -> {:ok, Map.new(@numbers, &{Atom.to_string(&1), Map.fetch!(built, &1)})}
      {:error, errors} -> {:error, errors |> List.wrap() |> Enum.map_join(" ", &sentence/1)}
    end
  end

  defp sentence(%{field: :in_a_row, action: :main_validator, message: message}), do: message

  defp sentence(%{field: name}) when is_map_key(@ranges, name) do
    first..last//_step = range(name)

    gettext("{$number}: use a whole number between {$low} and {$high}.",
      number: label(name),
      low: first,
      high: last
    )
  end

  defp sentence(_unknown), do: gettext("A rule has four numbers, and nothing else.")

  @doc "The number `name` in words, as its field, its card and its history say it."
  @spec label(atom()) :: String.t()
  def label(:runs), do: gettext("Runs before it may ask")
  def label(:in_a_row), do: gettext("The last ones in a row, all good")
  def label(:drop_after), do: gettext("Failed runs in a row that lower it")
  def label(:drop_checks), do: gettext("Runs in a row held by a check that lower it")
end
