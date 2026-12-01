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
        engine: [slice_seconds: 600, attempt_max_seconds: 1200, job_timeout_seconds: 1500],
        runs: [max_seconds: 86_400, count_waiting: false]

      defmodule MyExtension.AutomationLimits do
        use MishkaInstaller.Event.Hook, event: "automation:limits", initial: %{priority: 50}

        @impl true
        def call(%{site_id: _site, ceilings: ceilings} = data),
          do: {:reply, %{data | ceilings: Map.put(ceilings, :loops, 10)}}
      end

  How long a run may take sits between the app config and the event: a site's own Automation
  settings (`MishkaAutomation.Plugins.AutomationSettings`, `automation.runs.max_seconds` and
  `automation.runs.count_waiting`) win over the config when the site, or every site, set them. A
  workflow's own `limits.max_run_seconds` wins over them all (`run_limit/2`); `0` is no limit.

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
  @runs %{max_seconds: 86_400, count_waiting: false}

  @max_seconds_key "automation.runs.max_seconds"
  @count_waiting_key "automation.runs.count_waiting"

  @typedoc "Every default and ceiling, after the config and the event."
  @type t :: %{groups: map(), loops: map(), ceilings: map(), engine: map(), runs: map()}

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
      engine: configured(:engine, @engine),
      runs: :runs |> configured(@runs) |> set_by_site(site_id)
    }

    @event
    |> MishkaInstaller.Event.Hook.call(data)
    |> answered(data)
    |> Map.take([:groups, :loops, :ceilings, :engine, :runs])
  end

  @doc "The settings keys of a run's limit and whether waiting for a person counts against it."
  @spec setting_keys() :: %{max_seconds: String.t(), count_waiting: String.t()}
  def setting_keys, do: %{max_seconds: @max_seconds_key, count_waiting: @count_waiting_key}

  # A site's own value, else every site's, else what the config says (`MishkaCmsCore.Settings`).
  defp set_by_site(runs, site_id) do
    runs
    |> put_set(:max_seconds, MishkaCmsCore.Settings.get(@max_seconds_key, nil, site_id))
    |> put_set(:count_waiting, MishkaCmsCore.Settings.get(@count_waiting_key, nil, site_id))
  end

  defp put_set(runs, :max_seconds, seconds) when is_integer(seconds) and seconds >= 0,
    do: %{runs | max_seconds: seconds}

  defp put_set(runs, :count_waiting, count?) when is_boolean(count?),
    do: %{runs | count_waiting: count?}

  defp put_set(runs, _key, _unset), do: runs

  @doc """
  How long a run may take, in seconds, `nil` for no limit: the workflow's own
  `limits.max_run_seconds` when it set one, else `runs.max_seconds` of `defaults`; `0` is no limit.
  """
  @spec run_limit(integer() | nil, t()) :: pos_integer() | nil
  def run_limit(own, %{runs: %{max_seconds: site}}) do
    case own || site do
      seconds when is_integer(seconds) and seconds > 0 -> seconds
      _none -> nil
    end
  end

  defp configured(key, built_in),
    do: Map.merge(built_in, Map.new(Application.get_env(:mishka_automation, key, [])))

  defp answered(%{groups: _, loops: _, ceilings: _, engine: _, runs: _} = reply, _data), do: reply
  defp answered(_reply, data), do: data

  @doc "`value` held to the ceiling `key`."
  @spec clamp(integer() | nil, atom(), t()) :: integer() | nil
  def clamp(nil, _key, _defaults), do: nil
  def clamp(value, key, %{ceilings: ceilings}), do: min(value, Map.fetch!(ceilings, key))
end
