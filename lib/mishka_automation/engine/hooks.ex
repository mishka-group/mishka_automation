# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Hooks do
  @moduledoc """
  What another extension does around each step of a run, on three mishka_installer events, in
  their plugins' priority order (`MishkaAutomation.StepHooks` lists them for a page):

  | Event | When | Data | A plugin may |
  |---|---|---|---|
  | `"automation:step:before_run"` | before the step runs | `%{run:, step:, step_run:, item:, stop: nil}` | stop the step: put a sentence in `stop` (and `{:reply, :halt, data}` to end the chain) |
  | `"automation:step:after_run"` | the step answered | `%{run:, step:, step_run:, item:, outcome:, output:}` | read what it did |
  | `"automation:step:on_error"` | the step failed | `%{run:, step:, step_run:, item:, error:}` | read why |

  `item` is nil for a step the walker runs (a branch's item is in its run's data). In the chunk
  lane of a for-each (`MishkaAutomation.Engine.Chunks`) each event is called once per item, with
  `item: %{index:, value:}` and the chunk's step run: a plugin stops one item, not the chunk.

      defmodule MyExtension.QuietHours do
        use MishkaInstaller.Event.Hook,
          event: "automation:step:before_run",
          initial: %{priority: 50}

        @impl true
        def call(%{step: %{"type" => "http"}} = data),
          do: {:reply, :halt, %{data | stop: "No calls out between 22:00 and 06:00."}}

        def call(data), do: {:reply, data}
      end

  A step a plugin stops fails with its sentence, and its retry rule applies as to any failure. A
  plugin that raises fails the step (before or after it ran) with a plain sentence; the run's job
  goes on and the exception is logged by mishka_installer. An event with no plugin costs one
  lookup.

  ## Telemetry

  `[:mishka_cms, :automation_step_hook, :stopped]` when a plugin stops a step or raises, with
  `:run_id`, `:step_id`, `:event` and `:why` (`:stopped` or `:raised`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaInstaller.Event.Hook

  @before_run "automation:step:before_run"
  @after_run "automation:step:after_run"
  @on_error "automation:step:on_error"

  @doc "The three events, in the order a step meets them."
  @spec events() :: [String.t()]
  def events, do: [@before_run, @after_run, @on_error]

  @doc "Asks the plugins before a step runs: `:go`, or `{:stop, sentence}`."
  @spec before_run(map(), map(), map(), map() | nil) :: :go | {:stop, String.t()}
  def before_run(run, step, step_run, item \\ nil) do
    data = %{run: run, step: step, step_run: step_run, item: item, stop: nil}

    case Hook.call(@before_run, data, raised: :raised) do
      %{stop: stop} when is_binary(stop) and stop != "" ->
        stopped(@before_run, run, step, :stopped, stop)

      :raised ->
        stopped(@before_run, run, step, :raised, raised())

      _go ->
        :go
    end
  end

  @doc "Tells the plugins a step answered: `:ok`, or `{:stop, sentence}` when one of them raised."
  @spec after_run(map(), map(), map(), String.t(), term(), map() | nil) ::
          :ok | {:stop, String.t()}
  def after_run(run, step, step_run, outcome, output, item \\ nil) do
    data = %{
      run: run,
      step: step,
      step_run: step_run,
      item: item,
      outcome: outcome,
      output: output
    }

    case Hook.call(@after_run, data, raised: :raised) do
      :raised -> stopped(@after_run, run, step, :raised, raised())
      _told -> :ok
    end
  end

  @doc "Tells the plugins a step failed; the step fails whatever they answer."
  @spec on_error(map(), map(), map(), String.t(), map() | nil) :: :ok
  def on_error(run, step, step_run, error, item \\ nil) do
    Hook.call(@on_error, %{run: run, step: step, step_run: step_run, item: item, error: error})
    :ok
  end

  defp stopped(event, run, step, why, sentence) do
    :telemetry.execute([:mishka_cms, :automation_step_hook, :stopped], %{}, %{
      run_id: run.id,
      step_id: step["id"],
      event: event,
      why: why
    })

    {:stop, sentence}
  end

  defp raised, do: gettext("A plugin of this step failed, so the step did not go on.")
end
