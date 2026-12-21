# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Step do
  @moduledoc """
  The one Jido Action a piece runs (ADR 0004): it builds the step's settings from their stored
  data with the step type's own settings module, and calls the step type's `run/2` with
  `%{settings:, input:}` and the context the engine hands it (`given/2`): `:run_id`, `:step_id`,
  `:visit`, `:key`, the step's run row (`:step_run_id`, nil outside a run), the run's site
  (`:site_id`), the person who started the run (`:actor`, nil for a run nobody started) and how
  the run started (`:started_by_kind`: `:person`, `:schedule`, …), where a write of the step comes from (`:origin`,
  `MishkaAutomation.Engine.Origin`), the level the step runs at (`:level`, 1 to 4, the run's or the
  step's own lower one; nil in a sandbox run), which a step that gates its own calls reads (an
  agent's tools), the piece's own Durable id (`:piece_id`: a job that runs again keeps it, a piece
  woken by a wait has a new one), and `:resume` after a wait. Any other key with no value is left
  out, so a step that never waited sees no `:resume`.

  The Durable record keeps only the person's id (`:actor_id`); the user itself is the one the job
  lent for this execution (`MishkaAutomation.Engine.Actor.lend/3`), taken back here with no query.
  When the run names a person and no job lent them (they are gone), the step fails with a
  sentence that says so, and is not tried again: it never acts as nobody instead.

  An item of a chunk a step plugin stopped (`:stop` in the context, the plugin's sentence) fails
  with that sentence and the step type is not called (`MishkaAutomation.Engine.Chunks`).

  In a sandbox run (`:sandbox` in the context) `MishkaAutomation.Engine.Sandbox` answers first:
  a step with an outside effect, or one that asks a person, is written down instead of run, and a
  step the run gave a stand-in for (`:stand_in`) answers it.

  Every piece runs this same Action, and the step type is called by name, so the piece's Flow and
  its fingerprint do not change when a step type's code does: a deploy strands nothing but a step
  in flight, which the host tries again.
  """

  use Jido.Action, name: "automation_step", schema: Jido.Joi.map()
  alias MishkaAutomation.Plugins
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.{Actor, Sandbox}

  @impl true
  def run(params, _context), do: params |> context() |> run_step(params)

  defp run_step(%{stop: stop}, _params) when is_binary(stop), do: {:error, stop}

  defp run_step(context, %{type: type} = params) do
    with {:ok, module} <- step_type(Plugins.fetch(:step_types, type), type),
         {:ok, settings} <- settings(Plugins.values(module).settings, Map.get(params, :settings)) do
      input = Map.get(params, :data) || %{}

      case Sandbox.instead(module, settings, Map.put(context, :data, input)) do
        :run -> run_as(module, %{settings: settings, input: input}, context)
        recorded -> recorded
      end
    end
  end

  defp run_as(module, params, context) do
    case actor(context) do
      {:ok, actor} ->
        module.run(params, given(context, actor))

      :error ->
        {:error,
         %{message: gettext("The person who started this run is gone."), retryable: false}}
    end
  end

  defp actor(%{actor_id: id, run_id: run_id}) when is_binary(id), do: Actor.lent(run_id, id)
  defp actor(_context), do: {:ok, nil}

  @doc """
  The context a step type's `run/2` is handed, from the one its piece keeps and the person the
  run acts as: every key the piece keeps, `:site_id` (nil only outside a run) and `:actor` always
  there, and no `:actor_id`.
  """
  @spec given(map(), struct() | nil) :: map()
  def given(context, actor) do
    context
    |> Map.delete(:actor_id)
    |> Map.put_new(:site_id, nil)
    |> Map.put(:actor, actor)
  end

  defp step_type({:ok, module}, _type), do: {:ok, module}

  defp step_type(:error, type),
    do: {:error, plain("default", gettext_noop("There is no step type {$type}."), type: type)}

  defp settings(nil, _stored), do: {:ok, nil}

  defp settings(module, stored) do
    case module.builder(stored || %{}) do
      {:ok, settings} -> {:ok, settings}
      {:error, _errors} -> {:error, gettext("The step's settings no longer build.")}
    end
  end

  defp context(params) do
    for {key, value} <- Map.get(params, :context) || %{}, not is_nil(value), into: %{} do
      {context_key(key), value}
    end
  end

  defp context_key(key)
       when key in [
              :run_id,
              :step_id,
              :scope,
              :visit,
              :attempt,
              :key,
              :resume,
              :checkpoint,
              :now,
              :sandbox,
              :stand_in,
              :stop,
              :site_id,
              :actor_id,
              :step_run_id,
              :started_by_kind,
              :level,
              :piece_id
            ],
       do: key

  defp context_key(:origin), do: :origin
  defp context_key("origin"), do: :origin

  defp context_key("sandbox"), do: :sandbox
  defp context_key("stand_in"), do: :stand_in
  defp context_key("stop"), do: :stop
  defp context_key("site_id"), do: :site_id
  defp context_key("actor_id"), do: :actor_id
  defp context_key("step_run_id"), do: :step_run_id
  defp context_key("started_by_kind"), do: :started_by_kind
  defp context_key("level"), do: :level
  defp context_key("piece_id"), do: :piece_id

  defp context_key("checkpoint"), do: :checkpoint
  defp context_key("run_id"), do: :run_id
  defp context_key("step_id"), do: :step_id
  defp context_key("scope"), do: :scope
  defp context_key("visit"), do: :visit
  defp context_key("attempt"), do: :attempt
  defp context_key("key"), do: :key
  defp context_key("resume"), do: :resume
  defp context_key(key), do: key
end
