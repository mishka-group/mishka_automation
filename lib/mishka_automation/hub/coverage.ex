# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Coverage do
  @moduledoc """
  How much of the CMS the MCP hub reaches (#205): for each application, every Ash action of its
  domains, and whether a hub tool runs it, its `"agent:actions"` plugin skips it with a reason, or
  neither. An action with neither is `undeclared`: an agent cannot reach it, and nobody wrote why.
  `test/mishka_automation/hub/coverage_test.exs` fails on one.

  The domains are those every running `"agent:actions"` plugin declares
  (`MishkaCmsCore.Agent.Actions`) and every domain an application lists in its `:ash_domains`
  config, so a domain nobody declares counts all its actions as undeclared. An action is reached
  when a tool of the hub's catalogue (`MishkaAutomation.Hub.Catalog.tools/0`, every source: a
  derived map, a hand-written `"hub:tools"` tool or a Library operation) runs it, as the action a
  site user runs or as a master's twin; a derived map whose tool the catalogue dropped (its input
  schema did not build) is not reached. A skip's reason is the plugin's own
  (`MishkaCmsCore.Agent.Actions.report/1`); an action above the one site a key works for
  (`MishkaAutomation.Hub.Catalog.above_site?/1`) is skipped with that reason.

      Coverage.by_app()
      #=> %{mishka_automation: %{actions: 640, reached: 301, skipped: [{Run, :advance, "..."}, ...],
      #                          undeclared: [], domains: [MishkaAutomation]}, ...}

  `table/1` writes the numbers as a Markdown table, so the docs quote counted numbers. Every read
  is of compiled modules and the kept catalogue: no query.
  """

  alias MishkaAutomation.Hub.Catalog
  alias MishkaCmsCore.Agent.Actions
  alias MishkaInstaller.Event.ModuleStateCompiler

  @above "a master's, for every site: a key works for one"

  @type counts() :: %{
          domains: [module()],
          actions: non_neg_integer(),
          reached: non_neg_integer(),
          skipped: [{module(), atom(), String.t()}],
          undeclared: [{module(), atom()}]
        }

  @doc "The coverage of every installed application, by the application that holds each domain."
  @spec by_app() :: %{atom() => counts()}
  def by_app, do: of(domains(), plugins(), Catalog.tools())

  @doc """
  The domains the hub should reach: those every running `"agent:actions"` plugin declares and
  those an application lists in its `:ash_domains` config.
  """
  @spec domains() :: [module()]
  def domains, do: Enum.flat_map(plugins(), & &1.declaration().domains) ++ configured()

  @doc """
  The actions the hub offers nobody since they are above the one site a key works for
  (`MishkaAutomation.Hub.Catalog.above_site?/1`), each with that reason.
  """
  @spec above() :: %{{module(), atom()} => String.t()}
  def above do
    for %{action: action} = map when not is_nil(action) <- Actions.all(),
        Catalog.above_site?(map),
        into: %{},
        do: {{map.resource, action}, @above}
  end

  @doc """
  The coverage of `domains` by the skips of `plugins` (`"agent:actions"` plugin modules) and the
  actions `tools` run, by application. `by_app/0` hands it what is installed; a test hands its own.
  """
  @spec of([module()], [module()], [%{resource: module(), action: atom() | nil}]) ::
          %{atom() => counts()}
  def of(domains, plugins, tools) do
    reached =
      tools
      |> Enum.flat_map(&[{&1.resource, &1.action}, {&1.resource, Map.get(&1, :master_action)}])
      |> MapSet.new()

    skipped =
      for plugin <- plugins,
          {resource, action, reason} <- Actions.report(plugin).skipped,
          into: above(),
          do: {{resource, action}, reason}

    domains
    |> Enum.uniq()
    |> Enum.filter(&Spark.Dsl.is?(&1, Ash.Domain))
    |> Enum.group_by(&Application.get_application/1)
    |> Map.new(fn {app, held} -> {app, counted(held, reached, skipped)} end)
  end

  @doc """
  `coverage` as a Markdown table: each application's actions, those a tool reaches, those skipped
  with a reason and those undeclared, then the total.
  """
  @spec table(%{atom() => counts()}) :: String.t()
  def table(coverage) do
    rows =
      coverage
      |> Enum.sort_by(fn {app, _counts} -> to_string(app) end)
      |> Enum.map(fn {app, counts} -> row(to_string(app), counts) end)

    total =
      coverage
      |> Map.values()
      |> Enum.reduce(%{actions: 0, reached: 0, skipped: [], undeclared: []}, fn counts, sum ->
        %{
          actions: sum.actions + counts.actions,
          reached: sum.reached + counts.reached,
          skipped: sum.skipped ++ counts.skipped,
          undeclared: sum.undeclared ++ counts.undeclared
        }
      end)

    Enum.join(
      [
        "| Application | Actions | A hub tool | Skipped with a reason | Undeclared |",
        "|---|---|---|---|---|"
      ] ++ rows ++ [row("**All**", total)],
      "\n"
    )
  end

  defp row(name, counts),
    do:
      "| #{name} | #{counts.actions} | #{counts.reached} | #{length(counts.skipped)} | #{length(counts.undeclared)} |"

  defp counted(domains, reached, skipped) do
    present =
      for domain <- domains,
          resource <- Ash.Domain.Info.resources(domain),
          %{name: action} <- Ash.Resource.Info.actions(resource),
          do: {resource, action}

    {tools, rest} = Enum.split_with(present, &MapSet.member?(reached, &1))
    {kept, undeclared} = Enum.split_with(rest, &Map.has_key?(skipped, &1))

    %{
      domains: domains,
      actions: length(present),
      reached: length(tools),
      skipped:
        Enum.map(kept, fn {resource, action} = key -> {resource, action, skipped[key]} end),
      undeclared: undeclared
    }
  end

  @doc "The running `\"agent:actions\"` plugin modules, in the installer's order."
  @spec plugins() :: [module()]
  def plugins do
    case ModuleStateCompiler.event_module(Actions.event()) do
      nil -> []
      module -> Enum.map(module.initialize().plugins, & &1.name)
    end
  end

  defp configured do
    for {app, _description, _version} <- Application.loaded_applications(),
        domain <- List.wrap(Application.get_env(app, :ash_domains)),
        Code.ensure_loaded?(domain),
        do: domain
  end
end
