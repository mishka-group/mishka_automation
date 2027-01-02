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

  alias Ash.Query.Combination
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.StepCheck

  @gates 24
  @rows 20 * @gates

  @typedoc "One gate."
  @type gate :: :pass | :fail | :unknown

  @typedoc "What a pack's newest gates said, the oldest first, and the entries (`MishkaAutomation.Evals.Packs.entry/2`) whose answers differ."
  @type t :: %{gates: [gate()], unsteady: MapSet.t(String.t())}

  @doc "How many gates of a pack are read."
  @spec most() :: pos_integer()
  def most, do: @gates

  @doc "The newest #{@gates} gates of each pack of `keys` on `site_id`: one query, none for no pack."
  @spec last([String.t()], String.t()) :: %{String.t() => t()}
  def last([], _site_id), do: %{}

  def last(keys, site_id) do
    {checks, opts} = Reads.system(StepCheck, site_id)

    for {{_site_id, key}, said} <- keys |> Enum.map(&{site_id, &1}) |> newest_of(checks, opts),
        into: %{},
        do: {key, said}
  end

  @doc "`last/2` of packs of more than one site, each named by its site and its key: one query, none for no pack."
  @spec across([place]) :: %{place => t()} when place: {String.t(), String.t()}
  def across([]), do: %{}

  def across(places) do
    {checks, opts} = Reads.system(StepCheck, nil)
    newest_of(places, checks, opts)
  end

  defp newest_of([first | more] = places, checks, opts) do
    rows =
      checks
      |> Ash.Query.combination_of([
        Combination.base(newest(first)) | Enum.map(more, &Combination.union_all(newest(&1)))
      ])
      |> Ash.read!(opts)
      |> Enum.group_by(&{&1.site_id, &1.pack})

    Map.new(places, &{&1, said(rows[&1] || [])})
  end

  defp newest({site_id, pack}) do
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
    for {{asked_in, _version, work}, same} <-
          Enum.group_by(rows, &{&1.asked_in, &1.check_version, &1.work}),
        work != nil,
        said = MapSet.new(same, & &1.status),
        :pass in said and :fail in said,
        entry <- asked_in,
        into: MapSet.new(),
        do: entry
  end
end
