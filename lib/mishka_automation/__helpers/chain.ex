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

  defp replied(module, state, event) do
    case function_exported?(module, :call, 2) do
      true -> module.call(state, nil)
      false -> module.call(state)
    end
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
