# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Hooks do
  @moduledoc """
  What another extension does around each step of a run, on three mishka_installer events, in
  their plugins' priority order:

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

  ## Listing them

  `all/0` and `of_event/1` list what acts around a step, as the One step type page's Hooks tab
  shows it (#63): for each event, the engine's own acts first, then every plugin mishka_installer
  holds on it, in priority order, with its status, read from the installer's own registry
  (`MishkaInstaller.Event.Event.get(:event, …)`), never a copy. The engine's acts are not plugins
  and cannot be stopped: they are listed so a page shows the whole order a step goes through.

      Hooks.of_event("automation:step:before_run")
      # => [%{key: "automation.act_as", own?: true, priority: 0, label: "Acts as the person who started the run, …", …},
      #     %{key: "MyExtension.QuietHours", own?: false, priority: 50, status: :started, …}]

  ## Telemetry

  `[:mishka_cms, :automation_step_hook, :stopped]` when a plugin stops a step or raises, with
  `:run_id`, `:step_id`, `:event` and `:why` (`:stopped` or `:raised`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Events
  alias MishkaInstaller.Event.Hook

  @before_run Events.step_before_run()
  @after_run Events.step_after_run()
  @on_error Events.step_on_error()

  @typedoc "One act around a step, as `of_event/1` lists it."
  @type hook :: %{
          event: String.t(),
          key: String.t(),
          label: String.t(),
          priority: integer(),
          own?: boolean(),
          status: atom() | nil,
          module: module() | nil
        }

  @doc "The three events, in the order a step meets them."
  @spec events() :: [String.t()]
  def events, do: [@before_run, @after_run, @on_error]

  @doc "Every act around a step, event by event, the engine's first, then the plugins' by priority."
  @spec all() :: [hook()]
  def all, do: Enum.flat_map(events(), &of_event/1)

  @doc "The acts on one of the three events: the engine's own, then the plugins' by priority."
  @spec of_event(String.t()) :: [hook()]
  def of_event(event) do
    plugins =
      :event
      |> MishkaInstaller.Event.Event.get(event)
      |> Enum.sort_by(& &1.priority)
      |> Enum.map(fn plugin ->
        %{
          event: event,
          key: inspect(plugin.name),
          label: inspect(plugin.name),
          priority: plugin.priority,
          own?: false,
          status: plugin.status,
          module: plugin.name
        }
      end)

    own(event) ++ plugins
  end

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

  defp own(@before_run) do
    [
      own_act(
        @before_run,
        "automation.act_as",
        gettext("Acts as the person who started the run, on the run's site only")
      ),
      own_act(
        @before_run,
        "automation.sandbox",
        gettext("In a sandbox run, writes down an outside action instead of doing it")
      )
    ]
  end

  defp own(@after_run),
    do: [
      own_act(@after_run, "automation.save_output", gettext("Saves the step's output and log"))
    ]

  defp own(@on_error) do
    [
      own_act(
        @on_error,
        "automation.retry",
        gettext("Tries the step again by its retry rule, then follows its error path")
      )
    ]
  end

  defp own(_event), do: []

  defp own_act(event, key, label),
    do: %{event: event, key: key, label: label, priority: 0, own?: true, status: nil, module: nil}

  defp raised, do: gettext("A plugin of this step failed, so the step did not go on.")
end
