# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.Monthly do
  @moduledoc """
  The month budget "Give access" sets for a person (#32): their one `MishkaAutomation.Budget` of the
  month, made or changed as the person on the page, so the budget's policies decide.
  """

  require Ash.Query

  alias MishkaAutomation.{Budget, Scope}

  @doc """
  Holds the person `user_id` of `site_id` to `cap` US dollars a month, as `actor`: `budget_id`, the
  budget it wrote (nil when it was that already), and `was_cap`, its cap before (nil for a new one).
  """
  @spec set(String.t(), Decimal.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  def set(user_id, cap, site_id, actor) do
    Budget
    |> Ash.Query.filter(scope == :person and scope_id == ^user_id and period == :month)
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, nil} -> made(user_id, cap, site_id, actor)
      {:ok, budget} -> changed(budget, cap, actor, Decimal.equal?(budget.cap, cap))
      {:error, error} -> {:error, error}
    end
  end

  defp made(user_id, cap, site_id, actor) do
    params = %{scope: :person, scope_id: user_id, period: :month, cap: cap}

    with {:ok, budget} <- Scope.create(Budget, :set, params, actor, site_id),
         do: {:ok, %{budget_id: budget.id, was_cap: nil}}
  end

  defp changed(_budget, _cap, _actor, true), do: {:ok, %{budget_id: nil, was_cap: nil}}

  defp changed(budget, cap, actor, false) do
    with {:ok, _held} <- Scope.update(budget, :change, %{cap: cap}, actor),
         do: {:ok, %{budget_id: budget.id, was_cap: budget.cap}}
  end

  @doc "Takes back what `set/4` did: a new budget goes, a changed one has its old cap again."
  @spec back(String.t(), Decimal.t() | nil, String.t(), map()) :: :ok | {:error, term()}
  def back(id, was_cap, site_id, actor) do
    case Ash.get(Budget, id, tenant: site_id, authorize?: false, not_found_error?: false) do
      {:ok, nil} ->
        :ok

      {:ok, budget} when is_nil(was_cap) ->
        Scope.destroy(budget, :remove, actor)

      {:ok, budget} ->
        with {:ok, _b} <- Scope.update(budget, :change, %{cap: was_cap}, actor), do: :ok

      {:error, error} ->
        {:error, error}
    end
  end
end
