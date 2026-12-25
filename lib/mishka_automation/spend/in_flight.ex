# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.InFlight do
  @moduledoc """
  The worst cases of the calls still in flight (#258, #272), one `MishkaAutomation.SpendHold` row
  each, so calls sent at once near a cap cannot pass it together: a call's cost reaches the day
  lines only once it answered, so without this every call started before the first one answered
  would see the same spend.

    * `held/1` is what the calls of a site hold now, in one read, and `against/2` what of it
      counts against one budget.
    * `hold/3` keeps a call's worst case and its row's id in the calling process. The budget gate
      calls it in the transaction that holds the locks of the call's budgets
      (`MishkaAutomation.Spend.applies/2` with `lock: true`), so each call of a budget sees every
      hold taken before it and exactly as many go as fit, on any number of nodes.
    * `release/0` lets the calling process's hold go: `MishkaAutomation.AI.Call` calls it when
      its call ends, whatever it answered (an answer, a refusal, an error, a snooze, a timeout,
      a stop), and the gate's `Release` once the call's usage row is kept
      (`"automation:spend:recorded"`). One query, none for a process that holds nothing.

    * `release_run/2` lets every hold of a run go: its steps' processes were ended with it.

  A process makes one call at a time, so it lets its last hold go before it takes the next. A
  killed call releases nothing: its hold counts until its `until`, then for nothing, and
  `MishkaAutomation.SpendHold`'s `:forget` deletes the row.
  """

  require Ash.Query
  require Logger

  alias MishkaAutomation.SpendHold

  @mine {__MODULE__, :hold}
  @scopes [
    workflow: :workflow_id,
    project: :project_id,
    team: :team_id,
    person: :person_id
  ]

  @doc "The holds of the calls of `site_id` in flight now. One query."
  @spec held(String.t()) :: [SpendHold.t()]
  def held(site_id) do
    SpendHold
    |> Ash.Query.filter(until > ^DateTime.utc_now())
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  @doc "What of `holds` (`held/1`) counts against `budget`, in US dollars."
  @spec against([SpendHold.t()], map()) :: Decimal.t()
  def against(holds, budget) do
    holds
    |> Enum.filter(&counts?(&1, budget))
    |> Enum.reduce(Decimal.new(0), &Decimal.add(&1.amount, &2))
  end

  defp counts?(_hold, %{scope: :site}), do: true

  defp counts?(hold, %{scope: scope, scope_id: id}),
    do: Map.fetch!(hold, Keyword.fetch!(@scopes, scope)) == id

  @doc "What of `holds` (`held/1`) the run `run_id` holds, in US dollars."
  @spec of_run([SpendHold.t()], String.t()) :: Decimal.t()
  def of_run(holds, run_id) do
    holds
    |> Enum.filter(&(&1.run_id == run_id))
    |> Enum.reduce(Decimal.new(0), &Decimal.add(&1.amount, &2))
  end

  @doc "What of `holds` (`held/1`) the steps of the group `group` hold in the run `run_id`, in US dollars."
  @spec of_group([SpendHold.t()], String.t(), String.t()) :: Decimal.t()
  def of_group(holds, run_id, group),
    do: holds |> Enum.filter(&(group in &1.groups)) |> of_run(run_id)

  @doc "What of `holds` (`held/1`) is held at the provider `provider_id`, in US dollars."
  @spec at_provider([SpendHold.t()], String.t()) :: Decimal.t()
  def at_provider(holds, provider_id) do
    holds
    |> Enum.filter(&(&1.provider_id == provider_id))
    |> Enum.reduce(Decimal.new(0), &Decimal.add(&1.amount, &2))
  end

  @doc """
  Holds `amount` dollars of the calling process's call for at most `until_ms` milliseconds.
  `subject` says the site and what the call counts against (`:site_id`, and `:workflow_id`,
  `:project_id`, `:team_id`, `:person_id`, `:run_id`, `:groups`, `:provider_id` when it has them). An amount of
  zero holds nothing.
  """
  @spec hold(map(), Decimal.t(), pos_integer()) :: :ok
  def hold(%{site_id: site_id} = subject, %Decimal{} = amount, until_ms) do
    case Decimal.compare(amount, 0) do
      :gt -> subject |> Map.delete(:site_id) |> kept(site_id, amount, until_ms)
      _nothing -> :ok
    end
  end

  defp kept(subject, site_id, amount, until_ms) do
    until = DateTime.add(DateTime.utc_now(), until_ms, :millisecond)

    hold =
      SpendHold
      |> Ash.Changeset.for_create(:hold, Map.merge(subject, %{amount: amount, until: until}),
        tenant: site_id,
        authorize?: false
      )
      |> Ash.create!()

    Process.put(@mine, {site_id, hold.id})
    :ok
  end

  @doc "Lets the calling process's hold go, if it holds one."
  @spec release() :: :ok
  def release do
    case Process.delete(@mine) do
      {site_id, id} -> SpendHold |> Ash.Query.filter(id == ^id) |> let_go(site_id)
      nil -> :ok
    end
  end

  @doc "Lets every hold of the run `run_id` go (`MishkaAutomation.Resources.Actions.EndWork`). One query."
  @spec release_run(String.t(), String.t()) :: :ok
  def release_run(site_id, run_id),
    do: SpendHold |> Ash.Query.filter(run_id == ^run_id) |> let_go(site_id)

  # A hold that cannot be deleted now stops counting at its `until`: the call's answer matters more.
  defp let_go(holds, site_id) do
    holds
    |> Ash.bulk_destroy(:release, %{},
      tenant: site_id,
      authorize?: false,
      strategy: :atomic,
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{} -> Logger.warning("A model call's hold was not released: site #{site_id}")
    end
  end
end
