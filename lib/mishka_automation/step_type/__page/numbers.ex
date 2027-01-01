# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Page.Numbers do
  @moduledoc """
  The numbers of the One step type page (#63), of one site or of every site for a master on All sites
  (a *scope*, `MishkaAutomation.Hub.Numbers.scope/2`):

    * `used_by/2`: its workflows that hold a step of the type (`Workflow.step_types`, archived
      ones left out), one count, which the page reads with the record for its tab;
    * `read/2`, the step runs of the type in one query: `runs_today` (steps that started today,
      UTC), `usual_ms` (the median time of one step that ended well in the last 7 days, over
      the steps with a time of their own, or nil)
      and `failed_share` (the share of its steps that failed in the last 7 days, or nil before any
      ended).

  One site's are read as the system, every site's through the reads held to masters: they count steps and
  workflows and show none of them, and the page opens only for the library or workflow area. Nil has
  nothing to count.

  ## Telemetry

    * `[:mishka_cms, :automation_step_type, :numbers]` after `read/2`, with the measurement
      `:runs_today` and the metadata `:key` and `:site_id`.
  """

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Hub.Numbers, as: HubNumbers
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.{StepRun, Workflow}

  @event [:mishka_cms, :automation_step_type, :numbers]

  @typedoc "The numbers of its step runs."
  @type t :: %{
          runs_today: non_neg_integer(),
          usual_ms: non_neg_integer() | nil,
          failed_share: float() | nil
        }

  @doc "The telemetry event of a read, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "The numbers of the step runs of the type `key` in `scope`."
  @spec read(String.t(), HubNumbers.scope()) :: {:ok, t()} | {:error, term()}
  def read(_key, nil), do: {:ok, %{runs_today: 0, usual_ms: nil, failed_share: nil}}

  def read(key, scope) do
    with {:ok, steps} <- steps(key, scope) do
      numbers = %{
        runs_today: steps.today || 0,
        usual_ms: Reads.whole(steps.usual),
        failed_share: share(steps.failed || 0, steps.ended || 0)
      }

      :telemetry.execute(@event, %{runs_today: numbers.runs_today}, %{
        key: key,
        site_id: if(is_binary(scope), do: scope)
      })

      {:ok, numbers}
    end
  end

  @doc "How many of the workflows in `scope` hold the step type `key` (archived ones left out)."
  @spec used_by(String.t(), HubNumbers.scope()) :: {:ok, non_neg_integer()} | {:error, term()}
  def used_by(_key, nil), do: {:ok, 0}

  def used_by(key, scope) do
    action = if is_binary(scope), do: :holding_step_type, else: :master_holding_step_type

    Workflow
    |> Ash.Query.for_read(action, %{key: key}, read_as(scope))
    |> Ash.count(read_as(scope))
  end

  defp read_as(site_id) when is_binary(site_id), do: [tenant: site_id, authorize?: false]
  defp read_as(master), do: [actor: master, authorize?: false]

  defp step_runs(site_id) when is_binary(site_id), do: Ash.Query.new(StepRun)
  defp step_runs(master), do: Ash.Query.for_read(StepRun, :every_site, %{}, read_as(master))

  defp steps(key, scope) do
    week = DateTime.add(DateTime.utc_now(), -7, :day)
    today = SiteClock.day_start(scope)
    of_week = Ash.Query.filter(StepRun, inserted_at >= ^week)

    aggregates = [
      {:today, :count, query: Ash.Query.filter(StepRun, inserted_at >= ^today)},
      {:ended, :count, query: Ash.Query.filter(of_week, state in [:succeeded, :failed])},
      {:failed, :count, query: Ash.Query.filter(of_week, state == :failed)},
      {:usual, :custom,
       field: :run_ms,
       type: :float,
       implementation: {MishkaAutomation.StepType.Page.Numbers.Median, field: :run_ms},
       query: Ash.Query.filter(of_week, state == :succeeded and run_ms > 0)}
    ]

    scope
    |> step_runs()
    |> Ash.Query.filter(type == ^key)
    |> Ash.aggregate(aggregates, read_as(scope))
  end

  defp share(_failed, 0), do: nil
  defp share(failed, ended), do: failed / ended

  defmodule Median do
    @moduledoc "The median of the number field `field:`, Postgres' `percentile_cont(0.5)`."
    use Ash.Resource.Aggregate.CustomAggregate
    use AshPostgres.CustomAggregate

    require Ecto.Query

    @impl true
    def dynamic(opts, binding) do
      Ecto.Query.dynamic(
        [],
        fragment(
          "percentile_cont(0.5) WITHIN GROUP (ORDER BY ?)",
          field(as(^binding), ^opts[:field])
        )
      )
    end
  end
end
