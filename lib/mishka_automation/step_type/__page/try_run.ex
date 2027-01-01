# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Page.TryRun do
  @moduledoc """
  "Run it once in the sandbox" of the One step type page's "Try its form" window (#63): the
  step the form holds, run once, and what it did, as the Templates page's "Try it" runs a
  template (`MishkaAutomation.Template.Page.Try`).

  A sandbox run needs its workflow, so `start/3` makes a try first
  (`:create_step_type_try`, or `:master_create_step_type_try` on the site picked in the top bar,
  `MishkaAutomation.Resources.Changes.FromStepType`): a hidden draft of that one step, never
  listed, dropped when the page that made it ends (`Try.watch/2`). It drops the try the window made before (`Try.drop/2`) and starts
  one sandbox run of the new one (`MishkaAutomation.Engine.Sandbox`): reads are real, an outside
  action is only written down, a person's step is answered by the sandbox.

  `result/2` reads the run and its step (two queries) as the window's panel: how the run ended
  (`Try.outcome/1`), what the step did and found in the Templates try's words (`Try.found/4`:
  "Status 200 in 35 ms."), its outcome and error, and the address of the run's page opened on the
  step, where its log is.

  ## Telemetry

    * `[:mishka_cms, :automation_step_type, :tried]` when a try's run starts, with the metadata
      `:step_type`, `:workflow_id` and `:run_id`.
  """

  alias MishkaAutomation.{Run, Scope, Workflow}
  alias MishkaAutomation.StepType.Page.TryForm
  alias MishkaAutomation.Template.Page.Try
  alias MishkaAutomationWeb.Routes

  @tried [:mishka_cms, :automation_step_type, :tried]

  @doc "The telemetry event of a step type's try started, see the moduledoc."
  @spec events() :: %{tried: [atom()]}
  def events, do: %{tried: @tried}

  @doc """
  Makes a try of the step `form` holds and starts one sandbox run of it, as `opts`' `:actor` on
  the site `opts`' `:tenant`, after dropping `previous`, the try made before (or nil). A try that
  cannot be made is `{:error, nil, error}`; one made whose run cannot start is
  `{:error, workflow, error}`.
  """
  @spec start(TryForm.t(), Workflow.t() | nil, keyword()) ::
          {:ok, Workflow.t(), Run.t()} | {:error, Workflow.t() | nil, term()}
  def start(%TryForm{} = form, previous, opts) do
    :ok = Try.drop(previous, opts)
    actor = Keyword.fetch!(opts, :actor)
    site_id = Keyword.fetch!(opts, :tenant)

    params = %{
      step_type: form.key,
      step_name: form.name,
      output: form.output,
      settings: form.settings || %{}
    }

    with {:ok, workflow} <- made(params, actor, site_id) do
      run(form.key, workflow, actor)
    end
  end

  defp made(params, actor, site_id) do
    made = Scope.create(Workflow, :create_step_type_try, params, actor, site_id)

    case Try.watch(made, actor: actor) do
      {:ok, workflow} -> {:ok, workflow}
      {:error, error} -> {:error, nil, error}
    end
  end

  defp run(key, workflow, actor) do
    params = %{workflow_id: workflow.id, sandbox: true, input: %{}}

    case Scope.create(Run, :start, params, actor, workflow.site_id) do
      {:ok, run} ->
        :telemetry.execute(@tried, %{}, %{
          step_type: key,
          workflow_id: workflow.id,
          run_id: run.id
        })

        {:ok, workflow, run}

      {:error, error} ->
        {:error, workflow, error}
    end
  end

  @doc """
  What the try's run `run_id` did, read with `opts` (`actor`, `tenant`): `%{run_id:, state:,
  step_id:, status:, outcome:, detail:, error:, path:}`, `state` as `Try.outcome/1` says it and
  `status` as `Try.found/4`. Nil when the run is gone.
  """
  @spec result(String.t(), keyword()) :: map() | nil
  def result(run_id, opts) do
    case MishkaAutomation.get_run(run_id, opts) do
      {:ok, run} -> read(run, opts)
      {:error, _gone} -> nil
    end
  end

  defp read(run, opts) do
    step = List.first((run.definition || %{})["steps"] || []) || %{}
    step_id = step["id"]
    latest = run |> Try.step_runs(opts) |> Map.get(step_id, []) |> List.last()
    settings = step["settings"] || %{}
    found = Try.found(latest, settings, Try.ended?(run), Try.named([settings], opts[:actor]))

    Map.merge(found, %{
      run_id: run.id,
      state: Try.outcome(run),
      step_id: step_id,
      outcome: latest && latest.outcome,
      path: Routes.run_path(run.id, step: step_id)
    })
  end
end
