# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Defaults do
  @moduledoc """
  The one place that knows a group rule's default and every ceiling (ADR 0006). Nothing else reads
  the config. From least to most specific: the built-in value, the app config, then the
  `"automation:limits"` event, where a plugin changes them by code (per site, when it is given one):

      config :mishka_automation,
        groups: [on_failure: "fail", join: "all", max_parallel: 10, max_items: 1000,
                 max_depth: 3, max_branches: 5000],
        loops: [default: 2, max: 5],
        ceilings: [max_parallel: 50, max_items: 10_000, max_depth: 5, max_branches: 100_000,
                   loops: 100],
        engine: [slice_seconds: 600, attempt_max_seconds: 1200, job_timeout_seconds: 1500]

      defmodule MyExtension.AutomationLimits do
        use MishkaInstaller.Event.Hook, event: "automation:limits", initial: %{priority: 50}

        @impl true
        def call(%{site_id: _site, ceilings: ceilings} = data),
          do: {:reply, %{data | ceilings: Map.put(ceilings, :loops, 10)}}
      end

  A workflow's own `limits` and a group's `rules` sit above the defaults
  (`MishkaAutomation.Workflow.GroupRules`). A ceiling is the app's word: a value above it is refused
  when a version is published, and the engine clamps to it at run time, so lowering a ceiling never
  makes an old version stop building. There is no settings page for these yet; the event is where
  one plugs in.
  """

  @event "automation:limits"

  @groups %{
    on_failure: "fail",
    join: "all",
    max_parallel: 10,
    max_items: 1000,
    max_depth: 3,
    max_branches: 5000
  }
  @loops %{default: 2, max: 5}
  @ceilings %{
    max_parallel: 50,
    max_items: 10_000,
    max_depth: 5,
    max_branches: 100_000,
    loops: 100
  }
  @engine %{slice_seconds: 600, attempt_max_seconds: 1200, job_timeout_seconds: 1500}

  @typedoc "Every default and ceiling, after the config and the event."
  @type t :: %{groups: map(), loops: map(), ceilings: map(), engine: map()}

  @doc "The event a plugin changes the defaults and ceilings on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The defaults and ceilings for `site_id` (nil: every site's)."
  @spec get(String.t() | nil) :: t()
  def get(site_id \\ nil) do
    data = %{
      site_id: site_id,
      groups: configured(:groups, @groups),
      loops: configured(:loops, @loops),
      ceilings: configured(:ceilings, @ceilings),
      engine: configured(:engine, @engine)
    }

    @event
    |> MishkaInstaller.Event.Hook.call(data)
    |> answered(data)
    |> Map.take([:groups, :loops, :ceilings, :engine])
  end

  defp configured(key, built_in),
    do: Map.merge(built_in, Map.new(Application.get_env(:mishka_automation, key, [])))

  defp answered(%{groups: _, loops: _, ceilings: _, engine: _} = reply, _data), do: reply
  defp answered(_reply, data), do: data

  @doc "`value` held to the ceiling `key`."
  @spec clamp(integer() | nil, atom(), t()) :: integer() | nil
  def clamp(nil, _key, _defaults), do: nil
  def clamp(value, key, %{ceilings: ceilings}), do: min(value, Map.fetch!(ceilings, key))
end
