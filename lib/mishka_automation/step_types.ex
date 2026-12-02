# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes do
  @moduledoc """
  Every step type a workflow can use: the core's own (`MishkaAutomation.StepTypes.Core`, always
  first) and every extension's, gathered from the `"automation:step_types"` event of
  mishka_installer. An extension adds its own with a plugin:

      defmodule MyExtension.AutomationStepTypes do
        use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 50}

        @impl true
        def call(%{types: types} = data),
          do: {:reply, %{data | types: types ++ [MyExtension.StepTypes.Ping]}}
      end

  and supervises it in its application, as `MishkaAutomation.Application` does. Nothing is cached:
  the event is asked each time, so turning a plugin off removes its step types at once. A module
  that is not a step type is dropped, and when two step types have one key the first one wins.

  ## Turned off on a site

  A site may turn a step type off (`MishkaAutomation.StepTypeSwitch`). `all/0` still lists it, so a
  live version that holds it keeps running; `usable/1` leaves it out, for the builder's library,
  and `off_keys/1` names the ones a new version may not hold.
  """

  require Ash.Query

  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepTypes.Core

  @event "automation:step_types"

  @doc "The event an extension's plugin listens on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "Every step type module, core first, one per key."
  @spec all() :: [module()]
  def all do
    extensions = @event |> MishkaInstaller.Event.Hook.call(%{types: []}) |> extension_types()

    (Core.types() ++ extensions)
    |> Enum.filter(&StepType.step_type?/1)
    |> Enum.uniq_by(& &1.__step_type__().key)
  end

  defp extension_types(%{types: types}) when is_list(types), do: types
  defp extension_types(_reply), do: []

  @doc "The step type module of `key`."
  @spec fetch(String.t()) :: {:ok, module()} | :error
  def fetch(key) when is_binary(key) do
    case Enum.find(all(), &(&1.__step_type__().key == key)) do
      nil -> :error
      module -> {:ok, module}
    end
  end

  def fetch(_key), do: :error

  @doc "Every step type's `MishkaAutomation.StepType.info/1`."
  @spec infos() :: [StepType.info()]
  def infos, do: Enum.map(all(), &StepType.info/1)

  @doc """
  The step types `site_id` may add to a workflow: `all/0` without the ones turned off there. One
  query; `nil` (no site) is every step type.
  """
  @spec usable(String.t() | nil) :: [module()]
  def usable(site_id) do
    off = off_keys(site_id)
    Enum.reject(all(), &MapSet.member?(off, &1.__step_type__().key))
  end

  @doc "The keys of the step types turned off on `site_id`, read as the system (one query)."
  @spec off_keys(String.t() | nil) :: MapSet.t(String.t())
  def off_keys(nil), do: MapSet.new()

  def off_keys(site_id) do
    MishkaAutomation.StepTypeSwitch
    |> Ash.Query.filter(off == true)
    |> Ash.Query.select([:key])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> MapSet.new(& &1.key)
  end
end
