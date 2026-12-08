# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Hooks do
  @moduledoc """
  What another extension does around each step of a run, on three mishka_installer events, in
  their plugins' priority order:

  | Event | When | Data | A plugin may |
  |---|---|---|---|
  | `"automation:step:before_run"` | before the step runs | `%{run:, step:, step_run:, item:, stop: nil}` | stop the step: put a sentence in `stop` (and `{:reply, :halt, data}` to end the chain); or change what the step is set to: a new `step["settings"]` |
  | `"automation:step:after_run"` | the step answered | `%{run:, step:, step_run:, item:, outcome:, output:}` | read what it did, or change its `output` (the step's output is what the plugins answer) |
  | `"automation:step:on_error"` | the step failed | `%{run:, step:, step_run:, item:, error:}` | read why |

  ## Each site's pipeline

  Which plugins run, and in which order, is the site's step pipeline
  (`MishkaAutomation.Settings.Pipeline.chain/2`): the installer's compiled chain as it is, until
  the site moves a hook or switches one (or its whole package) off on the Settings page; then the
  engine calls the remaining plugins itself, in the site's order, with the same rules as the
  installer's chain (`{:reply, data}` goes on, `{:reply, :halt, data}` ends it, anything else or a
  raise fails like a raise). A change applies from the next step of every run.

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
  and cannot be stopped: they are listed so a page shows the whole order a step goes through. Each
  carries the priority it shows at in a site's step pipeline (`MishkaAutomation.Settings.Pipeline`):
  "act as" 0, "sandbox" 5 and "level gate" 10 before the step (`MishkaAutomation.Engine.Walk`
  decides the gate before any plugin of the step runs), "retry" 10 if it fails, "save the output"
  20 after it, so a check at 10 is drawn before the output is saved.

      Hooks.of_event("automation:step:before_run")
      # => [%{key: "automation.act_as", own?: true, priority: 0, label: "Acts as the person who started the run, …", …},
      #     %{key: "MyExtension.QuietHours", own?: false, priority: 50, status: :started, …}]

  ## Telemetry

    * `[:mishka_cms, :automation_step_hook, :ran]` (`ran_event/0`) each time the plugins of one
      event ran for one step (or one start), with the measurement `:duration` (native units) and
      the metadata `:event`, `:site_id`, `:chain` (`:installer` or `:site`) and `:outcome`
      (`:go`, `:changed`, `:stopped` or `:raised`). An event with no plugin sends none.
    * `[:mishka_cms, :automation_step_hook, :stopped]` when a plugin stops a step or raises, with
      `:run_id`, `:step_id`, `:event` and `:why` (`:stopped` or `:raised`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Events
  alias MishkaAutomation.Settings.Pipeline
  alias MishkaInstaller.Event.Hook

  @before_run Events.step_before_run()
  @after_run Events.step_after_run()
  @on_error Events.step_on_error()
  @ran [:mishka_cms, :automation_step_hook, :ran]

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

  @doc "The telemetry event of each run of an event's plugins, see the moduledoc."
  @spec ran_event() :: [atom()]
  def ran_event, do: @ran

  @doc """
  Runs the plugins of `event` for `site_id` on `data`, in the site's pipeline
  (`MishkaAutomation.Settings.Pipeline.chain/2`): what they answer, `data` when none is on, or
  `:raised` when one raised or answered something else than `{:reply, data}` or
  `{:reply, :halt, data}`. `MishkaAutomation.Engine.BeforeStart` asks it too.
  """
  @spec call(String.t(), map(), String.t() | nil) :: term()
  def call(event, data, site_id) do
    case Pipeline.chain(event, site_id) do
      :none ->
        data

      :installer ->
        timed(event, site_id, :installer, data, fn ->
          Hook.call(event, data, raised: :raised)
        end)

      modules ->
        timed(event, site_id, :site, data, fn -> chained(modules, data, event) end)
    end
  end

  defp timed(event, site_id, chain, data, fun) do
    started = System.monotonic_time()
    reply = fun.()

    :telemetry.execute(@ran, %{duration: System.monotonic_time() - started}, %{
      event: event,
      site_id: site_id,
      chain: chain,
      outcome: outcome(data, reply)
    })

    reply
  end

  defp outcome(_data, :raised), do: :raised
  defp outcome(_data, %{stop: stop}) when is_binary(stop) and stop != "", do: :stopped
  defp outcome(_data, %{refuse: refuse}) when is_binary(refuse) and refuse != "", do: :stopped
  defp outcome(data, data), do: :go
  defp outcome(_data, _reply), do: :changed

  # The site's own chain, with the installer's rules: a plugin's raise is caught here as the
  # installer's compiled chain catches it, so one plugin never stops the run's job.
  defp chained(modules, data, event) do
    Enum.reduce_while(modules, data, fn module, state ->
      case module.call(state) do
        {:reply, next} -> {:cont, next}
        {:reply, :halt, next} -> {:halt, next}
        other -> {:halt, refused(event, module, other)}
      end
    end)
  rescue
    exception ->
      Logger.error(
        "[mishka_automation] a plugin of #{event} raised: " <>
          Exception.format(:error, exception, __STACKTRACE__)
      )

      :raised
  end

  defp refused(event, module, reply) do
    Logger.error(
      "[mishka_automation] #{inspect(module)} on #{event} answered #{inspect(reply, limit: 5)}, not {:reply, data}"
    )

    :raised
  end

  @doc """
  Asks the plugins before a step runs: `:go`; `{:go, settings}` when they changed what the step
  is set to (`step["settings"]`); or `{:stop, sentence}`.
  """
  @spec before_run(map(), map(), map(), map() | nil) ::
          :go | {:go, map()} | {:stop, String.t()}
  def before_run(run, step, step_run, item \\ nil) do
    data = %{run: run, step: step, step_run: step_run, item: item, stop: nil}
    settings = step["settings"]

    case call(@before_run, data, run.site_id) do
      %{stop: stop} when is_binary(stop) and stop != "" ->
        stopped(@before_run, run, step, :stopped, stop)

      :raised ->
        stopped(@before_run, run, step, :raised, raised())

      %{step: %{"settings" => changed}} when changed != settings and is_map(changed) ->
        {:go, changed}

      _go ->
        :go
    end
  end

  @doc """
  Tells the plugins a step answered: `:ok`; `{:ok, output}` when they changed its output; or
  `{:stop, sentence}` when one of them raised.
  """
  @spec after_run(map(), map(), map(), String.t(), term(), map() | nil) ::
          :ok | {:ok, term()} | {:stop, String.t()}
  def after_run(run, step, step_run, outcome, output, item \\ nil) do
    data = %{
      run: run,
      step: step,
      step_run: step_run,
      item: item,
      outcome: outcome,
      output: output
    }

    case call(@after_run, data, run.site_id) do
      :raised -> stopped(@after_run, run, step, :raised, raised())
      %{output: changed} when changed != output -> {:ok, changed}
      _told -> :ok
    end
  end

  @doc "Tells the plugins a step failed; the step fails whatever they answer."
  @spec on_error(map(), map(), map(), String.t(), map() | nil) :: :ok
  def on_error(run, step, step_run, error, item \\ nil) do
    call(
      @on_error,
      %{run: run, step: step, step_run: step_run, item: item, error: error},
      run.site_id
    )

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
        gettext("Acts as the person who started the run, on the run's site only"),
        0
      ),
      own_act(
        @before_run,
        "automation.sandbox",
        gettext("In a sandbox run, writes down an outside action instead of doing it"),
        5
      ),
      own_act(
        @before_run,
        "automation.level_gate",
        gettext(
          "Refuses a step the site's blocklist names, and holds one the workflow's level may not run alone until a person lets it"
        ),
        10
      )
    ]
  end

  defp own(@after_run),
    do: [
      own_act(
        @after_run,
        "automation.save_output",
        gettext("Saves the step's output and log"),
        20
      )
    ]

  defp own(@on_error) do
    [
      own_act(
        @on_error,
        "automation.retry",
        gettext("Tries the step again by its retry rule, then follows its error path"),
        10
      )
    ]
  end

  defp own(_event), do: []

  defp own_act(event, key, label, priority),
    do: %{
      event: event,
      key: key,
      label: label,
      priority: priority,
      own?: true,
      status: nil,
      module: nil
    }

  defp raised, do: gettext("A plugin of this step failed, so the step did not go on.")
end
