# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.PackGates do
  @moduledoc """
  How the packs of checks of a site did on live runs (#337), from the verdicts the engine keeps
  (`MishkaAutomation.StepCheck`), never of a sandbox run.

  A **gate** is one reading of a step's work by a pack: `:fail` when a check of it said no, `:unknown`
  when one gave no answer, else `:pass`. A check is **unsteady** when the same version of it said yes
  and no of the same work, so its word is worth less until somebody looks at it.
  """

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias Ash.Query.Combination
  alias MishkaAutomation.StepCheck

  @gates 24
  @rows 20 * @gates
  @week 7

  @typedoc "One gate."
  @type gate :: :pass | :fail | :unknown

  @typedoc "What a pack's newest gates said, the oldest first, and the checks whose answers differ."
  @type t :: %{gates: [gate()], unsteady: MapSet.t(String.t())}

  @doc "How many gates of a pack are read."
  @spec most() :: pos_integer()
  def most, do: @gates

  @doc "The newest #{@gates} gates of each pack of `keys` on `site_id`: one query, none for no pack."
  @spec last([String.t()], String.t()) :: %{String.t() => t()}
  def last([], _site_id), do: %{}

  def last([first | more], site_id) do
    rows =
      StepCheck
      |> Ash.Query.new()
      |> Ash.Query.combination_of([
        Combination.base(newest(first, site_id))
        | Enum.map(more, &Combination.union_all(newest(&1, site_id)))
      ])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.group_by(& &1.pack)

    Map.new([first | more], &{&1, said(rows[&1] || [])})
  end

  defp newest(pack, site_id) do
    [
      filter: expr(site_id == ^site_id and pack == ^pack and run.sandbox == false),
      sort: [inserted_at: :desc, id: :desc],
      limit: @rows
    ]
  end

  defp said(rows) do
    gates =
      rows
      |> Enum.sort_by(& &1.inserted_at, {:desc, DateTime})
      |> Enum.chunk_by(& &1.step_run_id)
      |> Enum.take(@gates)
      |> Enum.reverse()
      |> Enum.map(&gate/1)

    %{gates: gates, unsteady: unsteady(rows)}
  end

  @doc """
  What one reading of a pack says.

      iex> MishkaAutomation.Evals.PackGates.gate([%{status: :pass}, %{status: :skipped}])
      :pass
      iex> MishkaAutomation.Evals.PackGates.gate([%{status: :no_result}, %{status: :fail}])
      :fail
      iex> MishkaAutomation.Evals.PackGates.gate([%{status: :pass}, %{status: :no_result}])
      :unknown
  """
  @spec gate([%{status: atom()}]) :: gate()
  def gate(rows) do
    cond do
      Enum.any?(rows, &(&1.status == :fail)) -> :fail
      Enum.any?(rows, &(&1.status == :no_result)) -> :unknown
      true -> :pass
    end
  end

  defp unsteady(rows) do
    for {{name, _version, work}, same} <-
          Enum.group_by(rows, &{&1.name, &1.check_version, &1.work}),
        work != nil,
        said = MapSet.new(same, & &1.status),
        :pass in said and :fail in said,
        into: MapSet.new(),
        do: name
  end

  @doc "How often the check `name` of `pack` was asked in the last #{@week} days, and how it answered: one query."
  @spec week(String.t(), String.t(), String.t()) :: %{
          asked: non_neg_integer(),
          failed: non_neg_integer(),
          unknown: non_neg_integer()
        }
  def week(pack, name, site_id) do
    since = DateTime.add(DateTime.utc_now(), -@week, :day)

    StepCheck
    |> Ash.Query.filter(pack == ^pack and name == ^name and inserted_at >= ^since)
    |> StepCheck.answered(tenant: site_id, authorize?: false)
  end
end
