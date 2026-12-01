# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Plugins.BuilderKind do
  @moduledoc """
  Adds the workflow builder (`MishkaAutomationWeb.Builder.WorkflowKind`) to mishka_cms_builder, on
  its `builder:kinds` registry. Supervised by `MishkaAutomation.Application` only when the builder
  is installed, so a host without it has no workflow builder and nothing else changes.
  """
  use MishkaInstaller.Event.Hook, event: "builder:kinds", initial: %{priority: 50}

  @impl true
  def call(%{kinds: kinds} = payload),
    do: {:reply, %{payload | kinds: kinds ++ [MishkaAutomationWeb.Builder.WorkflowKind]}}
end

defmodule MishkaAutomation.Plugins.BuilderGroupKeys do
  @moduledoc """
  Gives a group the builder adds to a workflow a key the draft accepts
  (`MishkaAutomation.Workflow.Draft`, lower case letters, digits and `_`, at most 24): a
  `builder:node:before_add_container` plugin, for the workflow builder's sessions only. The
  builder names a new container `c` and a random id, which a group key may not hold.
  """
  use MishkaInstaller.Event.Hook,
    event: "builder:node:before_add_container",
    initial: %{priority: 50}

  @key ~r/^[a-z][a-z0-9_]{0,23}$/

  @impl true
  def call(%{op: %{item: item} = op, meta: %{section: "automation.workflow"}} = payload)
      when is_map(item) do
    case given(item) do
      id when is_binary(id) ->
        {:reply, payload}

      nil ->
        keyed = item |> Map.delete(:id) |> Map.put("id", key())
        {:reply, %{payload | op: %{op | item: keyed}}}
    end
  end

  def call(payload), do: {:reply, payload}

  defp given(item) do
    plain = Map.new(item, fn {key, value} -> {to_string(key), value} end)

    case plain["id"] do
      id when is_binary(id) -> if Regex.match?(@key, id), do: id
      _none -> nil
    end
  end

  # "g_" and eight letters and digits: 36^8 keys, and the builder refuses a key already taken.
  defp key do
    suffix =
      for _ <- 1..8, into: "", do: <<Enum.random(~c"abcdefghijklmnopqrstuvwxyz0123456789")>>

    "g_" <> suffix
  end
end
