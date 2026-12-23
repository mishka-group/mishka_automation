# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.Chain do
  @moduledoc """
  Runs the plugins of a mishka_installer event one by one, with the rules of the installer's
  compiled chain (`{:reply, data}` goes on, `{:reply, :halt, data}` ends it), so a plugin that
  fails is named: the installer's own `raised:` answer names none. A gate needs the name to say
  which plugin held or refused it (`MishkaAutomation.Engine.Hooks`, the agent step's tool fence,
  `"hub:checks"`, `"hub:rules"`, `"hub:open_gate"`, `"automation:ai:before_call"`).

  Each call answers:

    * what the plugins answer, or `data` when no plugin is on the event;
    * `{:raised, plugin}` when `plugin` raised or answered something else than `{:reply, data}`
      or `{:reply, :halt, data}`: the plugins after it did not run, and the exception is logged
      with its stacktrace, as the installer logs it;
    * `:cannot_run` when one of the event's plugins is started but not loaded (as while the
      installer compiles one again), so the installer runs none of them.

  An `exit` or a `throw` from a plugin is not caught, as in the installer's chain. No query.

  `checked/3` runs the same chain for an event some of whose plugins may be left out
  (`MishkaAutomation.Knowledge.Search`): a plugin is a gate unless its module exports `optional?/0`
  answering `true`, each answer is checked before the next plugin sees it, and no failure of a
  plugin, an `exit` and a `throw` among them, reaches the caller.
  """

  require Logger

  alias MishkaInstaller.Event.{Hook, ModuleStateCompiler}

  @doc """
  Runs the installer's chain of `event` on `data`: the plugins of its compiled module
  (`MishkaInstaller.Event.ModuleStateCompiler.event_module/1`, so a plugin the installer stopped
  is not in it), in its order. An event with no plugin, or whose plugins cannot run, is answered
  by the installer itself.
  """
  @spec run(String.t(), term()) :: term()
  def run(event, data) do
    case ModuleStateCompiler.event_module(event) do
      nil -> Hook.call(event, data)
      module -> installed(module.mode(), module, event, data)
    end
  end

  defp installed(:ok, module, event, data),
    do: run(event, data, Enum.map(module.initialize().plugins, & &1.name))

  defp installed(_cannot_run, _module, event, data),
    do: Hook.call(event, data, cannot_run: :cannot_run)

  @doc """
  Runs `modules`, plugins of `event`, on `data` in their order, as `run/2` answers: a site's own
  chain (`MishkaAutomation.Settings.Pipeline.chain/2`). A plugin that takes `meta` (`call/2`) is
  handed none, as the installer's chain hands it the `meta` of a call that gives none.
  """
  @spec run(String.t(), term(), [module()]) :: term()
  def run(event, data, modules) do
    Enum.reduce_while(modules, data, fn module, state ->
      case replied(module, state, event) do
        {:reply, next} -> {:cont, next}
        {:reply, :halt, next} -> {:halt, next}
        {:raised, ^module} = raised -> {:halt, raised}
        other -> {:halt, refused(event, module, other)}
      end
    end)
  end

  @typedoc "What a plugin of a checked chain is: a gate, unless its `optional?/0` answers true."
  @type part :: :gate | :optional

  @doc """
  Runs the installer's chain of `event` on `data`, each answer checked by `fits?` (handed the
  plugin's part, the data it was given and the data it answered) before the next plugin sees it.
  A plugin fails when it raises, throws or exits (a call of its own that timed out exits), when it
  answers something else than `{:reply, data}` or `{:reply, :halt, data}`, or data that does not
  fit. An optional plugin that halts the chain fails too: a gate after it would not run.

  It answers, with the optional plugins that failed and were left out, in their order:

    * `{:ok, data, left_out}`, what the plugins answered;
    * `{:raised, plugin, left_out}` when a gate failed: the plugins after it did not run;
    * `:cannot_run` when the event's plugins cannot run, whatever the installer answers then.

  The log names the event, the plugin, the kind of failure and where in the plugin it happened,
  never the exception's message, an argument or the data: they may hold what a person typed.
  """
  @spec checked(String.t(), map(), (part(), map(), term() -> boolean())) ::
          {:ok, map(), [module()]} | {:raised, module(), [module()]} | :cannot_run
  def checked(event, data, fits?) do
    case ModuleStateCompiler.event_module(event) do
      nil -> {:ok, data, []}
      module -> checked(module.mode(), module, event, data, fits?)
    end
  end

  defp checked(:ok, module, event, data, fits?) do
    module.initialize().plugins
    |> Enum.map(& &1.name)
    |> Enum.reduce_while({:ok, data, []}, fn plugin, {:ok, state, left_out} ->
      part = part(plugin)

      case {tried(plugin, part, state, event, fits?), part} do
        {{:reply, next}, _part} -> {:cont, {:ok, next, left_out}}
        {{:reply, :halt, next}, _part} -> {:halt, {:ok, next, left_out}}
        {:failed, :optional} -> {:cont, {:ok, state, left_out ++ [plugin]}}
        {:failed, :gate} -> {:halt, {:raised, plugin, left_out}}
      end
    end)
  end

  # The installer's Discovery finds an event through the `Hook.call` it is handed to.
  defp checked(_cannot_run, _module, event, data, _fits?) do
    Hook.call(event, data, cannot_run: :cannot_run)
    :cannot_run
  end

  # A module that cannot say what it is stays a gate.
  defp part(module) do
    case Code.ensure_loaded?(module) and function_exported?(module, :optional?, 0) and
           module.optional?() do
      true -> :optional
      _other -> :gate
    end
  rescue
    _exception -> :gate
  catch
    _kind, _reason -> :gate
  end

  defp tried(module, part, state, event, fits?) do
    case {called(module, state), part} do
      {{:reply, next}, _part} ->
        fitting({:reply, next}, fits?.(part, state, next), module, event)

      {{:reply, :halt, next}, :gate} ->
        fitting({:reply, :halt, next}, fits?.(part, state, next), module, event)

      _no_reply ->
        fitting(nil, false, module, event)
    end
  rescue
    exception ->
      failed(module, event, "raised #{inspect(exception.__struct__)}", __STACKTRACE__)
  catch
    :exit, reason -> failed(module, event, "exited#{tag(reason)}", __STACKTRACE__)
    :throw, _thrown -> failed(module, event, "threw", __STACKTRACE__)
  end

  @doc """
  Calls `fun`, what the plugin `module` answers for a kind found on `event`, and checks the answer
  with `fits?`: `{:ok, answer}`, or `:failed` when it raised, threw, exited or answered something
  that does not fit, logged with the plugin's name as `checked/3` logs it. For a part whose
  failure must be said and never stop what called it (a check of an eval run).
  """
  @spec attempt(String.t(), module(), (-> answer), (answer -> boolean())) ::
          {:ok, answer} | :failed
        when answer: term()
  def attempt(event, module, fun, fits?) do
    answer = fun.()
    fitting({:ok, answer}, fits?.(answer), module, event)
  rescue
    exception ->
      failed(module, event, "raised #{inspect(exception.__struct__)}", __STACKTRACE__)
  catch
    :exit, reason -> failed(module, event, "exited#{tag(reason)}", __STACKTRACE__)
    :throw, _thrown -> failed(module, event, "threw", __STACKTRACE__)
  end

  defp fitting(reply, true, _module, _event), do: reply

  defp fitting(_reply, _misfit, module, event),
    do: failed(module, event, "answered what a plugin of this event may not", [])

  defp failed(module, event, how, stacktrace) do
    places =
      stacktrace
      |> Enum.take_while(&(elem(&1, 0) != __MODULE__))
      |> Enum.map(fn {module, function, arity, location} ->
        arity = if is_list(arity), do: length(arity), else: arity
        "\n    " <> Exception.format_stacktrace_entry({module, function, arity, location})
      end)

    Logger.error(
      "[mishka_automation] a plugin of event #{inspect(event)} #{how} (#{inspect(module)})#{places}"
    )

    :failed
  end

  defp tag(reason) when is_atom(reason), do: " with #{inspect(reason)}"
  defp tag({reason, _more}) when is_atom(reason), do: tag(reason)
  defp tag(_reason), do: ""

  defp called(module, state) do
    case function_exported?(module, :call, 2) do
      true -> module.call(state, nil)
      false -> module.call(state)
    end
  end

  defp replied(module, state, event) do
    called(module, state)
  rescue
    exception ->
      Logger.error(
        "[mishka_automation] a plugin of event #{inspect(event)} raised (#{inspect(module)}): " <>
          Exception.format(:error, exception, __STACKTRACE__)
      )

      {:raised, module}
  end

  defp refused(event, module, reply) do
    Logger.error(
      "[mishka_automation] #{inspect(module)} on #{inspect(event)} answered #{inspect(reply, limit: 5)}, not {:reply, data}"
    )

    {:raised, module}
  end
end
