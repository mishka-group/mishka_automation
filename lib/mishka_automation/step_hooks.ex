# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepHooks do
  @moduledoc """
  What acts around a step, as the One step type page's Hooks tab lists it (#63): for each of the
  three step events (`MishkaAutomation.Engine.Hooks`), the engine's own acts first, then every
  plugin mishka_installer holds on that event, in priority order, with its status. The plugins come
  from the installer's own registry (`MishkaInstaller.Event.Event.get(:event, …)`), never a copy.

      StepHooks.all()
      # => [%{event: "automation:step:before_run", key: "automation.act_as", own?: true,
      #       priority: 0, label: "Acts as the person who started the run", …},
      #     %{event: "automation:step:before_run", key: "MyExtension.QuietHours", own?: false,
      #       priority: 50, status: :started, …}, …]

  The engine's acts are not plugins and cannot be stopped: they are listed so a page shows the
  whole order a step goes through.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Hooks

  @typedoc "One act around a step."
  @type hook :: %{
          event: String.t(),
          key: String.t(),
          label: String.t(),
          priority: integer(),
          own?: boolean(),
          status: atom() | nil,
          module: module() | nil
        }

  @doc "Every act around a step, event by event, the engine's first, then the plugins' by priority."
  @spec all() :: [hook()]
  def all, do: Enum.flat_map(Hooks.events(), &of_event/1)

  @doc "The acts on one of the three events."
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

  defp own("automation:step:before_run") do
    [
      own_act(
        "automation:step:before_run",
        "automation.act_as",
        gettext("Acts as the person who started the run, on the run's site only")
      ),
      own_act(
        "automation:step:before_run",
        "automation.sandbox",
        gettext("In a sandbox run, writes down an outside action instead of doing it")
      )
    ]
  end

  defp own("automation:step:after_run") do
    [
      own_act(
        "automation:step:after_run",
        "automation.save_output",
        gettext("Saves the step's output and log")
      )
    ]
  end

  defp own("automation:step:on_error") do
    [
      own_act(
        "automation:step:on_error",
        "automation.retry",
        gettext("Tries the step again by its retry rule, then follows its error path")
      )
    ]
  end

  defp own(_event), do: []

  defp own_act(event, key, label),
    do: %{event: event, key: key, label: label, priority: 0, own?: true, status: nil, module: nil}
end
