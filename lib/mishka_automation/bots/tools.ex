# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Tools do
  @moduledoc """
  The tools a bot may be given (#59, "What it may use"), what its account holds for them, and the policy each
  one has for this bot (`MishkaAutomation.BotTool`).

  ## Which tools

  Every tool the MCP hub offers on the bot's site, an extension's and an outside server's too, but for:

    * one only a master, or only a person, may run;
    * one that only a wildcard permission opens;
    * what changes an account or a permission, and what changes Automation itself: a bot never gives itself a
      tool, raises its level or makes a key. It may keep a note and start a workflow.

  Who gives a tool must be able to use it (`beyond/3`), so making a bot never gives anybody more than they
  have.

  ## What its account holds

  For each tool the narrowest permission that opens it (`permissions/1`): the one the tool names, or the
  one its action's own policies ask for (`MishkaAutomation.Hub.Reach`). So a new extension's tool works for a
  bot with no word about bots in it.

  ## The strictest answer wins

  A policy only tightens. `:never` leaves the tool out of what the bot is offered, `:ask` puts each call on
  a card first (`MishkaAutomation.AI.StepType.Agent`, `ask_before`), and with `:alone` the site's rule of
  the tool and the bot's level still decide.
  """

  alias MishkaAutomation.Hub.{Catalog, Reach, Tool}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @own_changes ["knowledge.save", "runs.start"]
  # How many permissions one action may ask for, one after the other.
  @most_needs 5

  @doc "The tools a bot of `site_id` may be given. One query, for the site's outside servers."
  @spec all(String.t() | nil) :: [Tool.t()]
  def all(site_id), do: site_id |> Catalog.site_tools(nil) |> Enum.filter(&for_bots?/1)

  defp for_bots?(%{risk: :person}), do: false
  defp for_bots?(%{rule: rule}) when rule in [:person, :never], do: false

  defp for_bots?(tool) do
    needs = needs(tool)
    :none not in needs and ours?(tool, needs)
  end

  defp ours?(%{risk: :read}, _needs), do: true
  defp ours?(%{name: name}, _needs) when name in @own_changes, do: true
  defp ours?(%{server_id: id}, _needs) when is_binary(id), do: true

  # An extension's tool that changes a workflow asks for a permission of Automation.
  defp ours?(%{app: app, resource: resource}, needs),
    do:
      app != :mishka_automation and
        Ash.Resource.Info.domain(resource) != MishkaCmsCore.Accounts and
        not Enum.any?(needs, &String.contains?(&1, ":automation:"))

  @doc "Whether a bot of `site_id` may be given the tool `name` at all (`all/1`)."
  @spec for_bots?(String.t(), String.t() | nil) :: boolean()
  def for_bots?(name, site_id),
    do: site_id |> Catalog.site_tools(nil) |> Enum.any?(&(&1.name == name and for_bots?(&1)))

  @doc """
  The Library's entries of the tools a bot of `site_id` may still be given by `viewer`: all it may have, but the
  ones it has (`held`) and those the viewer may not use. What the picker of "Give it a tool" lists.
  """
  @spec pickable(String.t() | nil, map() | nil, [String.t()]) :: [Tools.t()]
  def pickable(site_id, viewer, held \\ []) do
    tools = all(site_id)
    beyond = tools |> Enum.map(& &1.name) |> beyond_of(tools, viewer)
    names = MapSet.new(tools, & &1.name) |> MapSet.difference(MapSet.new(held ++ beyond))

    site_id |> Catalog.site_library() |> Enum.filter(&MapSet.member?(names, &1.name))
  end

  @doc "The policy a tool starts with: one that only reads runs alone, any other asks first."
  @spec first_policy(String.t(), [Tool.t()]) :: :alone | :ask
  def first_policy(name, tools) do
    case Enum.find(tools, &(&1.name == name)) do
      %{risk: :read} -> :alone
      _changes -> :ask
    end
  end

  @doc "The permissions an account needs to use the tools `names`; an outside server's asks for none. No query."
  @spec permissions([String.t()]) :: [String.t()]
  def permissions(names) do
    Catalog.tools() |> Enum.filter(&(&1.name in names)) |> Enum.flat_map(&needs/1) |> Enum.uniq()
  end

  @doc "The permissions among those of every tool that `person`, with their permissions, holds. No query."
  @spec held(map()) :: [String.t()]
  def held(person) do
    Catalog.tools()
    |> Enum.flat_map(&needs/1)
    |> Enum.uniq()
    |> Enum.filter(&(is_binary(&1) and AccessPermissions.match?(person, %{}, permissions: [&1])))
  end

  defp needs(%{needs: [_one | _more] = names}), do: [narrowest(names)]
  defp needs(%{derived: true} = tool), do: tool |> plan() |> asked([])
  defp needs(_open_or_outside), do: []

  # What the action's policies ask for, one after the other, as a person who holds nothing finds out.
  defp asked(_plan, names) when length(names) >= @most_needs, do: names

  defp asked(plan, names) do
    case Reach.missing(plan, holder(names)) do
      [] -> names
      missing -> next(plan, names, narrowest(missing))
    end
  end

  defp next(_plan, _names, :none), do: [:none]
  defp next(plan, names, name), do: asked(plan, names ++ [name])

  defp holder(names),
    do: %{id: nil, site_id: "site", permissions: Enum.map(names, &%{name: &1})}

  # The first that is no wildcard: an area names its reading permission before its writing one. A tool that
  # only a wildcard opens is never a bot's.
  defp narrowest(names), do: Enum.find(names, :none, &(not String.contains?(&1, "*")))

  defp plan(%{reach: reach, action: action, master_action: master}),
    do: reach[action] || reach[master] || []

  @doc "The tool `name` as `site_id` has it, or nil. No query but for an outside server's."
  @spec named(String.t(), String.t() | nil) :: Tool.t() | nil
  def named("outside:" <> _tool = name, site_id),
    do: site_id |> Catalog.site_known() |> Enum.find(&(&1.name == name))

  def named(name, _site_id), do: Enum.find(Catalog.tools(), &(&1.name == name))

  @doc "The tools of `names` that `person` may not use themselves on `site_id`, so may not give or be served by."
  @spec beyond([String.t()], map() | nil, String.t() | nil) :: [String.t()]
  def beyond([], _person, _site_id), do: []
  def beyond(names, person, site_id), do: beyond_of(names, Catalog.site_known(site_id), person)

  defp beyond_of(_names, _tools, nil), do: []

  defp beyond_of(names, tools, person) do
    case AdminSite.master?(person) do
      true ->
        []

      false ->
        Enum.reject(names, &may_use?(Enum.find(tools, fn tool -> tool.name == &1 end), person))
    end
  end

  @doc "Whether `person`, with their permissions, may use `tool` themselves; a tool the site does not have is nobody's. No query."
  @spec may_use?(Tool.t() | nil, map()) :: boolean()
  def may_use?(nil, _person), do: false

  def may_use?(%{needs: [_one | _more] = names}, person),
    do: AccessPermissions.match?(person, %{}, permissions: names)

  def may_use?(%{derived: true} = tool, person), do: not Reach.refused?(plan(tool), person)
  def may_use?(_open_or_outside, _person), do: true
end
