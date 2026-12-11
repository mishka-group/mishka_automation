# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Memory do
  @moduledoc """
  Plans for the memory-run tests (#142), built from a short definition with no row: `steps` (each
  a map with `id` and `type`, a name and settings filled), `edges`, and `limits`, started by a
  webhook.
  """

  alias MishkaAutomation.Memory.Plan
  alias MishkaAutomation.Workflow.Definition

  @doc "The definition of `steps` and `edges`, dumped as a version keeps it."
  @spec definition([map()], [map()], map()) :: map()
  def definition(steps, edges \\ [], limits \\ %{}) do
    {:ok, built} =
      Definition.builder(%{
        "meta" => %{"name" => "Memory"},
        "triggers" => [%{"type" => "webhook", "settings" => %{"verify" => "none"}}],
        "steps" => Enum.map(steps, &named/1),
        "edges" => edges,
        "limits" => Map.put(limits, "run_mode", "memory")
      })

    Definition.dump(built)
  end

  defp named(step),
    do:
      step
      |> Map.put_new("name", step["id"])
      |> Map.put_new("settings", %{})
      |> Map.put_new("retry", %{"max_attempts" => 2, "backoff_seconds" => 1})

  @doc "The plan of `steps` and `edges` on `site_id`, or the findings that refused it."
  @spec plan([map()], [map()], keyword()) :: {:ok, Plan.t()} | {:error, [map()]}
  def plan(steps, edges \\ [], opts \\ []) do
    Plan.build(%{
      id: Ecto.UUID.generate(),
      workflow_id: Keyword.get_lazy(opts, :workflow_id, &Ecto.UUID.generate/0),
      site_id: Keyword.get_lazy(opts, :site_id, &Ecto.UUID.generate/0),
      definition: definition(steps, edges, Keyword.get(opts, :limits, %{}))
    })
  end

  @doc "`plan/3`, which must build."
  @spec plan!([map()], [map()], keyword()) :: Plan.t()
  def plan!(steps, edges \\ [], opts \\ []) do
    {:ok, plan} = plan(steps, edges, opts)
    plan
  end

  @doc "A walk's context: the run's key, its site, a deadline `ms` from now, waits up to 5 s."
  @spec ctx(Plan.t(), keyword()) :: map()
  def ctx(plan, opts \\ []) do
    %{
      key: Keyword.get(opts, :key, "run-1"),
      site_id: plan.site_id,
      actor: nil,
      deadline: System.monotonic_time(:millisecond) + Keyword.get(opts, :ms, 5_000),
      max_delay_ms: 5_000,
      start_key: "trigger",
      start_type: "webhook"
    }
  end
end
