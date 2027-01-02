# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.GroupRules do
  @moduledoc """
  A group's rules with every empty one filled (ADR 0006). For a default the most specific level
  that has a value wins: the group's own `rules`, then the workflow's `limits.group_defaults`,
  then the workflow's own limit of that name (`limits.max_parallel`, `limits.max_items`), then
  `MishkaAutomation.Settings.Defaults`. `MishkaAutomation.Workflow.Draft.compile/1` writes the result into
  the made join step's settings, so a published version keeps meaning what it meant the day it
  was published. Another extension that draws its own group form calls `resolve/3` and
  `MishkaAutomation.Plugins.infos/1` the same way the builder does.

  | Rule | Default | Meaning |
  |---|---|---|
  | `on_failure` | `fail` | the key of a failure rule (`MishkaAutomation.FailureRule`) |
  | `join` | `all` | the key of a join rule (`MishkaAutomation.JoinRule`) |
  | `count` | none | how many branches must succeed, for the `count` join rule |
  | `max_parallel` | 10 | how many branches run at once |
  | `max_items` | 1000 | how long a for-each list may be |
  | `time_limit_seconds` | none | how long the group may take, waits included; `0` is no limit |
  | `retry` | `%{times: 0, only: "failed", then: "pipe"}` | run the group again after it failed, then a fallback (`MishkaAutomation.Fallback`) |
  | `join_options`, `failure_options` | `%{}` | a plugin's own options |

  The ways a run leaves a group by at the same time (`MishkaAutomation.Workflow.Splits`) have rules of
  their own in the group's `rules.ways`, filled the same way by `ways/3`.
  """

  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Settings.Defaults

  @keys ~w(on_failure join count lane max_parallel max_items time_limit_seconds join_options failure_options)a
  @retry %{times: 0, only: "failed", then: "pipe"}

  @doc "The rules of `group`, every one filled, as the made join step's settings (string keys)."
  @spec resolve(map(), map(), Defaults.t()) :: map()
  def resolve(group, limits, defaults) do
    own = rules(group)
    workflow = group_defaults(limits)

    Map.new(@keys, fn key ->
      value =
        Value.first_non_nil([
          Map.get(own, key),
          Map.get(workflow, key) || Map.get(workflow, Atom.to_string(key)),
          limit(limits, key),
          Map.get(defaults.groups, key),
          blank(key)
        ])

      {Atom.to_string(key), value}
    end)
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.put("retry", retry(own, workflow, defaults))
  end

  @doc """
  The rules of the ways out of `group` (its `rules.ways`), every one filled as `resolve/3` fills a
  group's. Ways are never run again by themselves: when a loop comes back to the group after they
  failed, every way runs again, and none is kept from the round before.
  """
  @spec ways(map(), map(), Defaults.t()) :: map()
  def ways(group, limits, defaults) do
    %{rules: Map.get(rules(group), :ways)}
    |> resolve(limits, defaults)
    |> Map.put("retry", %{"times" => 0, "only" => "all", "then" => "pipe"})
  end

  defp retry(own, workflow, defaults) do
    group = plain(Map.get(own, :retry))
    shared = workflow |> Map.get(:retry, Map.get(workflow, "retry")) |> plain() |> stringed()
    app = Map.get(defaults.groups, :retry, %{})

    Map.new(@retry, fn {key, built_in} ->
      value =
        Value.first_non_nil([
          Map.get(group, key),
          Map.get(shared, Atom.to_string(key)),
          Map.get(app, key),
          built_in
        ])

      {Atom.to_string(key), value}
    end)
  end

  defp plain(%_{} = struct), do: Map.from_struct(struct)
  defp plain(map) when is_map(map), do: map
  defp plain(_none), do: %{}

  defp stringed(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp rules(%{rules: %_{} = rules}), do: Map.from_struct(rules)
  defp rules(%{rules: rules}) when is_map(rules), do: rules
  defp rules(_group), do: %{}

  defp group_defaults(%{group_defaults: defaults}) when is_map(defaults), do: defaults
  defp group_defaults(_limits), do: %{}

  defp limit(limits, key) when key in [:max_parallel, :max_items], do: Map.get(limits, key)
  defp limit(_limits, _key), do: nil

  defp blank(key) when key in [:join_options, :failure_options], do: %{}
  defp blank(_key), do: nil
end
