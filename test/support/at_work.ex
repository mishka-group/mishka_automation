# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AtWork do
  @moduledoc """
  Step types for engine tests that must act while a step runs: a step tells the test
  `{:at_work, step_id, pid}` and works until the test ends it with `finish/2`, with the answer it
  gives (`{:ok, …}`, `{:error, …}`) or `:crash`, which kills its process. `Kept` has an outside
  effect, so it runs as a Durable execution; `Plain` is harmless to repeat and runs in a task; `Ours`
  may answer effects the engine writes and delivers (`{:delivered, payload}`); `Asking` is of the kind
  that asks a model. `listen/0` names the test's process.
  """

  @test {__MODULE__, :test}

  defmodule Kept do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.at_work",
      label: "At work",
      summary: "Works until the test ends it.",
      kind: :tool,
      effect: :outside,
      repeat: :keyed,
      waits: true,
      outcomes: ["ok"]

    @impl MishkaAutomation.StepType
    def reads(_settings), do: []

    @impl Jido.Action
    def run(_params, context), do: MishkaAutomation.Test.AtWork.work(context)
  end

  defmodule Plain do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.at_work_plain",
      label: "At work, harmless",
      summary: "Works until the test ends it, and changes nothing.",
      kind: :tool,
      effect: :none,
      waits: true,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, context), do: MishkaAutomation.Test.AtWork.work(context)
  end

  defmodule Ours do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.at_work_ours",
      label: "At work, ours",
      summary: "Works until the test ends it, and answers effects of ours.",
      kind: :tool,
      effect: :undoable,
      repeat: :ours,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, context), do: MishkaAutomation.Test.AtWork.work(context)

    @impl MishkaAutomation.StepType
    def deliver(payload, _context) do
      MishkaAutomation.Test.AtWork.tell({:delivered, payload})
      :ok
    end
  end

  defmodule Chunked do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.at_work_chunked",
      label: "At work, in a chunk",
      summary: "Works until the test ends it, and never waits.",
      kind: :tool,
      effect: :none,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, context), do: MishkaAutomation.Test.AtWork.work(context)
  end

  defmodule Asking do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.at_work_asking",
      label: "At work, asking a model",
      summary: "Works until the test ends it, as a step that asks a model does.",
      kind: :ai,
      effect: :none,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, context), do: MishkaAutomation.Test.AtWork.work(context)
  end

  @doc "The calling process hears each step that is at work from now on."
  @spec listen() :: :ok
  def listen, do: :persistent_term.put(@test, self())

  @doc false
  def work(context) do
    tell({:at_work, context[:step_id], self()})

    receive do
      {:finish, :crash} -> Process.exit(self(), :kill)
      {:finish, answer} -> answer
    end
  end

  @doc false
  def tell(message), do: send(:persistent_term.get(@test), message)

  @doc "Ends the step working in `pid` with `answer`, or kills it (`:crash`)."
  @spec finish(pid(), term()) :: term()
  def finish(pid, answer), do: send(pid, {:finish, answer})
end
