# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Sandbox do
  @moduledoc """
  The sandbox lane (#56, #57): a run started in the sandbox reads for real and only writes down
  its outside actions. `MishkaAutomation.Engine.Step` asks `instead/3` before it calls a step
  type, for every piece and every item of a chunk, so no lane of the engine reaches past it.

    * A step whose type's `effect` is not `:none` (it changes something, here or elsewhere) is not
      run. It answers its first outcome, and its output says what it would have sent:
      `%{"recorded" => true, "would" => preview}`, the preview from the step type's optional
      `c:MishkaAutomation.StepType.preview/2`, else its settings with no secret. Its step run is
      marked `recorded`.
    * A step that asks a person (`kind: :human`) does not open a card: the sandbox answers it at
      once with its first outcome (an approval is approved), and its output says so.
    * Everything else runs as in a real run: a condition, a delay, a fan-out, a read with no effect.
    * A step the run gave a stand-in for (`MishkaAutomation.Run`'s `stand_ins`, its step id to
      `%{"outcome" => ..., "output" => ...}`) answers that outcome and output before any of the
      above, for a read too, for each item of a fan-out and for a person's step: the sandbox tries
      the path a real answer would take. Its step run is marked `recorded`, and its output carries
      `"stand_in" => true`.

  ## Telemetry

  `[:mishka_cms, :automation_sandbox, :recorded]` for each step the sandbox wrote down instead of
  running, with `:run_id`, `:step_id`, `:type` and `:why` (`:effect` or `:person`).
  `[:mishka_cms, :automation_sandbox, :stand_in]` for each step answered by its stand-in, with
  `:run_id`, `:step_id`, `:type` and `:outcome`.
  """

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Shapes

  @doc """
  What a step of `module` answers in place of running, given its built `settings` and the
  piece's context (with the step's run data as `:data`, for a preview that fills from it); `:run`
  when it runs for real (not a sandbox run, or a step with no effect).
  """
  @spec instead(module(), struct() | nil, map()) :: :run | {:ok, map()}
  def instead(
        module,
        _settings,
        %{sandbox: true, stand_in: %{"outcome" => outcome} = given} = context
      ) do
    %{key: type} = Plugins.values(module)

    :telemetry.execute([:mishka_cms, :automation_sandbox, :stand_in], %{}, %{
      run_id: context[:run_id],
      step_id: context[:step_id],
      type: type,
      outcome: outcome
    })

    output = given |> Map.get("output", %{}) |> Map.put("stand_in", true)
    {:ok, %{outcome: outcome, output: output, recorded: true}}
  end

  def instead(module, settings, %{sandbox: true} = context) do
    Plugins.values(module) |> why() |> answer(module, settings, context)
  end

  def instead(_module, _settings, _context), do: :run

  defp why(%{kind: :human}), do: :person
  defp why(%{effect: :none}), do: :run
  defp why(_info), do: :effect

  defp answer(:run, _module, _settings, _context), do: :run

  defp answer(why, module, settings, context) do
    %{outcomes: [outcome | _rest], key: type} = Plugins.values(module)

    :telemetry.execute([:mishka_cms, :automation_sandbox, :recorded], %{}, %{
      run_id: context[:run_id],
      step_id: context[:step_id],
      type: type,
      why: why
    })

    {:ok, %{outcome: outcome, output: output(why, module, settings, context), recorded: true}}
  end

  defp output(:person, _module, _settings, _context),
    do: %{"recorded" => true, "answered_by" => "sandbox"}

  defp output(:effect, module, settings, context),
    do: %{"recorded" => true, "would" => preview(module, settings, context)}

  defp preview(module, settings, context) do
    case function_exported?(module, :preview, 2) do
      true -> module.preview(settings, context)
      false -> settings |> Shapes.to_data() |> Lines.received()
    end
  end
end
