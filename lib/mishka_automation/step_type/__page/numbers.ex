# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Page.Numbers do
  @moduledoc """
  The numbers of the One step type page (#63) for one site:

    * `used_by/2`: its workflows that hold a step of the type (`Workflow.step_types`, archived
      ones left out), one count, which the page reads with the record for its tab;
    * `read/2`, the step runs of the type in one query: `runs_today` (steps that started today,
      UTC), `usual_ms` (the median time of one step that ended well in the last 7 days, over
      the steps with a time of their own, or nil)
      and `failed_share` (the share of its steps that failed in the last 7 days, or nil before any
      ended).

  The numbers are the site's, read as the system: they count steps and workflows and show none of
  them, and the page opens only for the library or workflow area. A site of nil (a master on All
  sites) has nothing to count.

  ## Telemetry

    * `[:mishka_cms, :automation_step_type, :numbers]` after `read/2`, with the measurement
      `:runs_today` and the metadata `:key` and `:site_id`.
  """

  require Ash.Query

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

  @doc "The numbers of the step runs of the type `key` on `site_id`."
  @spec read(String.t(), String.t() | nil) :: {:ok, t()} | {:error, term()}
  def read(_key, nil), do: {:ok, %{runs_today: 0, usual_ms: nil, failed_share: nil}}

  def read(key, site_id) do
    with {:ok, steps} <- steps(key, site_id) do
      numbers = %{
        runs_today: steps.today || 0,
        usual_ms: usual(steps.usual),
        failed_share: share(steps.failed || 0, steps.ended || 0)
      }

      :telemetry.execute(@event, %{runs_today: numbers.runs_today}, %{
        key: key,
        site_id: site_id
      })

      {:ok, numbers}
    end
  end

  @doc "How many of `site_id`'s workflows hold the step type `key` (archived ones left out)."
  @spec used_by(String.t(), String.t() | nil) :: {:ok, non_neg_integer()} | {:error, term()}
  def used_by(_key, nil), do: {:ok, 0}

  def used_by(key, site_id) do
    Workflow
    |> Ash.Query.for_read(:holding_step_type, %{key: key}, tenant: site_id, authorize?: false)
    |> Ash.count(tenant: site_id, authorize?: false)
  end

  defp steps(key, site_id) do
    week = DateTime.add(DateTime.utc_now(), -7, :day)
    today = DateTime.new!(Date.utc_today(), ~T[00:00:00])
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

    StepRun
    |> Ash.Query.filter(type == ^key)
    |> Ash.aggregate(aggregates, tenant: site_id, authorize?: false)
  end

  defp usual(nil), do: nil
  defp usual(ms) when is_number(ms), do: round(ms)
  defp usual(%Decimal{} = ms), do: ms |> Decimal.round() |> Decimal.to_integer()

  defp share(_failed, 0), do: nil
  defp share(failed, ended), do: failed / ended

  defmodule Median do
    @moduledoc "The median of the number field `field:`, Postgres' `percentile_cont(0.5)`."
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
