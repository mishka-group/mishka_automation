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
      script_ms: 1_000,
      script_mb: 16,
      start_key: "trigger",
      start_type: "webhook"
    }
  end

  @doc """
  Waits until `MishkaAutomation.Memory.Keeper` heard what was sent to it before: a changed setting
  is sent before its write returns, so after this the gate rows it drops are gone.
  """
  @spec gate_heard() :: :ok
  def gate_heard do
    _state = :sys.get_state(MishkaAutomation.Memory.Keeper)
    :ok
  end

  @doc """
  Runs `fun` and answers `{its answer, the sources of the database queries any process made
  meanwhile}`.
  """
  @spec queries_anywhere((-> term())) :: {term(), [String.t() | nil]}
  def queries_anywhere(fun) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    test = self()
    handler = "memory-queries-#{inspect(test)}"

    :ok =
      :telemetry.attach(
        handler,
        repo.config()[:telemetry_prefix] ++ [:query],
        &__MODULE__.queried/4,
        test
      )

    result =
      try do
        fun.()
      after
        :telemetry.detach(handler)
      end

    {result, drained([])}
  end

  @doc false
  def queried(_event, _measurements, meta, test), do: send(test, {:memory_query, meta[:source]})

  defp drained(found) do
    receive do
      {:memory_query, source} -> drained([source | found])
    after
      0 -> Enum.reverse(found)
    end
  end
end
