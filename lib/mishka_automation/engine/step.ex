# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Step do
  @moduledoc """
  The one Jido Action a piece runs (ADR 0004): it builds the step's settings from their stored
  data with the step type's own settings module, and calls the step type's `run/2` with
  `%{settings:, input:}` and the context the engine hands it (`:run_id`, `:step_id`, `:visit`,
  `:key`, and `:resume` after a wait; a key with no value is left out, so a step that never
  waited sees no `:resume`).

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

  alias MishkaAutomation.Engine.Sandbox

  @impl true
  def run(params, _context), do: params |> context() |> run_step(params)

  defp run_step(%{stop: stop}, _params) when is_binary(stop), do: {:error, stop}

  defp run_step(context, %{type: type} = params) do
    with {:ok, module} <- step_type(Plugins.fetch(:step_types, type), type),
         {:ok, settings} <- settings(Plugins.values(module).settings, Map.get(params, :settings)) do
      input = Map.get(params, :data) || %{}

      case Sandbox.instead(module, settings, Map.put(context, :data, input)) do
        :run -> module.run(%{settings: settings, input: input}, context)
        recorded -> recorded
      end
    end
  end

  defp step_type({:ok, module}, _type), do: {:ok, module}

  defp step_type(:error, type),
    do: {:error, gettext("There is no step type %{type}.", type: type)}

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
              :visit,
              :key,
              :resume,
              :checkpoint,
              :now,
              :sandbox,
              :stand_in,
              :stop
            ],
       do: key

  defp context_key("sandbox"), do: :sandbox
  defp context_key("stand_in"), do: :stand_in
  defp context_key("stop"), do: :stop

  defp context_key("checkpoint"), do: :checkpoint
  defp context_key("run_id"), do: :run_id
  defp context_key("step_id"), do: :step_id
  defp context_key("visit"), do: :visit
  defp context_key("key"), do: :key
  defp context_key("resume"), do: :resume
  defp context_key(key), do: key
end
