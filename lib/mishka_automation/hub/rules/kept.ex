# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules.Kept do
  @moduledoc """
  The hub's rules a person keeps for every site (a master on All sites: the master lock) and for
  one site (#193, ADR 0023), in one setting, `automation.hub.rules` (`key/0`), through
  `MishkaAutomation.Settings.Store`: the core's settings memory, no query.

  Each scope keeps its own map, a rule's id to the rule as `MishkaAutomation.Hub.Rule.kept/1`
  writes it. All sites' list and the site's list are **added together**, never merged key by key,
  so a site cannot replace or take away a master's rule: All sites' rules come with the source
  `:master`, the site's with `:site`.

  A rule is added or taken away only through `MishkaAutomation.ToolChange :rule`
  (`MishkaAutomation.Hub.Rules.add/3` and `remove/4`), so the setting and its line of the activity
  log are kept together. Writing the key takes the hub's manage area
  (`MishkaAutomation.Hooks.AutomationSettings`), and All sites' takes a master.
  """

  alias MishkaAutomation.Hub.{Rule, Rules}
  alias MishkaAutomation.Settings.Store

  @key "automation.hub.rules"

  @doc "The setting the rules are kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc """
  The rules kept for `site_id`: All sites' (source `:master`), then the site's own (source
  `:site`); for All sites (nil) only All sites'. A kept rule that no longer builds is left out.
  """
  @spec of(String.t() | nil) :: [Rule.t()]
  def of(nil), do: own(nil, :master)
  def of(site_id), do: own(nil, :master) ++ own(site_id, :site)

  @doc "The rules `site_id` itself keeps (All sites' own for nil), with the source they are read as."
  @spec own(String.t() | nil, :master | :site) :: [Rule.t()]
  def own(site_id, source) do
    @key
    |> Store.own(site_id)
    |> Enum.sort_by(fn {id, _rule} -> id end)
    |> Enum.flat_map(fn {id, map} ->
      case Rules.built(Map.put(map, "id", id), source) do
        {:ok, rule} -> [rule]
        {:error, _reason} -> []
      end
    end)
  end

  @doc "The map `site_id` itself keeps, a rule's id to its stored form (All sites' for nil)."
  @spec own_map(String.t() | nil) :: map()
  def own_map(site_id), do: Store.own(@key, site_id)

  @doc "`own` with `rule` added to it, under its id."
  @spec put(map(), Rule.t()) :: map()
  def put(own, %Rule{id: id} = rule),
    do: Map.put(own, id, rule |> Rule.kept() |> Map.delete("id"))

  @doc "The map `site_id` keeps after the rule `id` is taken away from it, or `:error` when it keeps none of that id."
  @spec removed(String.t() | nil, String.t()) :: {:ok, map(), Rule.t()} | :error
  def removed(site_id, id) do
    own = Store.own(@key, site_id)

    with {:ok, map} <- Map.fetch(own, id),
         {:ok, rule} <- Rules.built(Map.put(map, "id", id), :site) do
      {:ok, Map.delete(own, id), rule}
    else
      _none -> :error
    end
  end
end
