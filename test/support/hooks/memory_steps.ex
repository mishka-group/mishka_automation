# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.MemorySteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do:
      {:reply,
       %{
         data
         | modules:
             modules ++
               [
                 MishkaAutomation.Test.MemorySteps.Tries,
                 MishkaAutomation.Test.MemorySteps.Unsafe,
                 MishkaAutomation.Test.MemorySteps.Durable,
                 MishkaAutomation.Test.MemorySteps.Ours
               ]
       }}
end

defmodule MishkaAutomation.Test.MemorySteps do
  @moduledoc """
  Step types an extension would add, for the memory-run tests (#142): `test.memory_tries` and
  `test.memory_unsafe` say `memory: true`, `test.memory_durable` does not, and
  `test.memory_ours` says it but delivers its effects after the run (`repeat: :ours`). Each tells
  the pid in the run's `input.pid` that it ran (`{:tried, step_id, visit, key}`, then
  `{:context, context}`) and answers what `input.answer` names: `"ok"`, `"again"` (a failure
  another try may fix), `"final"` (one it will not), `"nap"` (a wait of 10 ms, then `ok`), `"ask"`
  (a wait for a person), `"raise"`, `"effects"` (`ok` with an effect to deliver), or `"hold"` (it
  waits for the message `:go`, as a call out waits, then `ok`), or `"trap"` (it traps exits, then holds).
  """

  @doc false
  def answer(%{input: data}, context) do
    input = data["input"] || %{}

    if is_pid(input["pid"]) do
      send(input["pid"], {:tried, context.step_id, context.visit, context.key})
      send(input["pid"], {:context, context})
    end

    answered(input["answer"] || "ok", context)
  end

  defp answered("ok", context), do: {:ok, %{outcome: "ok", output: %{"visit" => context.visit}}}

  defp answered("again", _context),
    do: {:error, %{message: "Try again.", retryable: true}}

  defp answered("final", _context),
    do: {:error, %{message: "It will not work.", retryable: false}}

  defp answered("nap", %{resume: _resumed} = context), do: answered("ok", context)

  defp answered("nap", _context),
    do: {:ok, %{wait: %{until: DateTime.add(DateTime.utc_now(), 10, :millisecond)}}}

  defp answered("ask", _context), do: {:ok, %{wait: %{decision: %{"question" => "Yes?"}}}}
  defp answered("raise", _context), do: raise("The step broke.")

  defp answered("hold", context) do
    MishkaAutomation.Memory.idle()

    receive do
      :go -> answered("ok", context)
    end
  end

  defp answered("effects", _context),
    do: {:ok, %{outcome: "ok", output: %{}, effects: [%{"to" => "someone"}]}}

  defp answered("trap", context) do
    Process.flag(:trap_exit, true)
    answered("hold", context)
  end

  defmodule Tries do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.memory_tries",
      label: "Tries",
      summary: "Answers what its input names.",
      kind: :auto,
      effect: :none,
      repeat: :harmless,
      memory: true,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(params, context), do: MishkaAutomation.Test.MemorySteps.answer(params, context)
  end

  defmodule Unsafe do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.memory_unsafe",
      label: "Unsafe",
      summary: "Answers what its input names; a repeat of it is unsafe.",
      kind: :auto,
      effect: :none,
      repeat: :unsafe,
      memory: true,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(params, context), do: MishkaAutomation.Test.MemorySteps.answer(params, context)
  end

  defmodule Durable do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.memory_durable",
      label: "Durable only",
      summary: "Has not said it runs in memory.",
      kind: :auto,
      effect: :none,
      repeat: :harmless,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(params, context), do: MishkaAutomation.Test.MemorySteps.answer(params, context)
  end

  defmodule Ours do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.memory_ours",
      label: "Ours",
      summary: "Says it runs in memory, but its effects are delivered after the run.",
      kind: :tool,
      effect: :undoable,
      repeat: :ours,
      memory: true,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(params, context), do: MishkaAutomation.Test.MemorySteps.answer(params, context)

    @impl MishkaAutomation.StepType
    def deliver(_payload, _context), do: :ok
  end
end
