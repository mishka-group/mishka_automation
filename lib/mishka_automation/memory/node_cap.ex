# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.NodeCap do
  @moduledoc """
  A master holds every server to at most this many memory runs in flight (#142, ADR 0017), kept
  in Settings, Memory runs (`key/0`, for every server) and never above the app's ceiling
  `ceilings.memory_at_once_node` (10,000), which is also the cap while none is kept.

  A start (`MishkaAutomation.Memory.Gate`) and the Keeper's numbers each second
  (`MishkaAutomation.Memory.Nodes`) read it from a persistent term (`get/0`), never the settings.
  `refresh/0` puts it again from the setting; `MishkaAutomation.Memory.Keeper` calls it when the
  setting changes on any node (`"setting:updated"`). The term is put only when the cap changes,
  since putting one costs a scan of every process. Until it is first put, `get/0` reads the
  setting once the core's settings are loaded (`MishkaCmsCore.Runtime.States.SettingsState`) and
  puts it; before then it answers the ceiling.
  """

  alias MishkaAutomation.Settings.Defaults
  alias MishkaCmsCore.Runtime.States.SettingsState

  @key "automation.memory.node_at_once"
  @term {__MODULE__, :cap}

  @doc "The setting a master keeps the cap under, for every server."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The app's ceiling of the cap (`ceilings.memory_at_once_node`), from the config."
  @spec ceiling() :: pos_integer()
  def ceiling, do: Map.get(Defaults.shipped().ceilings, :memory_at_once_node, 10_000)

  @doc "The cap now, see the moduledoc."
  @spec get() :: pos_integer()
  def get do
    case :persistent_term.get(@term, nil) do
      nil -> first()
      cap -> cap
    end
  end

  defp first do
    case Process.whereis(SettingsState) do
      nil -> ceiling()
      _loaded -> refresh()
    end
  end

  @doc "Reads the setting and puts the cap, when it changed. Answers the cap."
  @spec refresh() :: pos_integer()
  def refresh do
    cap = held(MishkaCmsCore.Settings.get(@key, nil))

    if :persistent_term.get(@term, nil) != cap, do: :persistent_term.put(@term, cap)
    cap
  end

  @doc "`value` as a cap: a whole number from 1 to the ceiling; anything else is the ceiling."
  @spec held(term()) :: pos_integer()
  def held(value) when is_integer(value) and value > 0, do: min(value, ceiling())
  def held(_value), do: ceiling()
end
