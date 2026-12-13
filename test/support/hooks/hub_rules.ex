# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.HubRules do
  @moduledoc """
  A test shop's `"hub:rules"` plugin, plain maps as a package that does not depend on Automation
  writes them (#193): one tool kept for a person, every permanent change asks first, a site user
  only reads, and one tool never from a workflow's step. The test project's tools stand for the shop's.
  """
  use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 50}

  @rules [
    %{tool: "hub_test:project:create", cap: :person, line: "Add a project"},
    %{tool: "hub_test:*", risks: [:permanent], cap: :ask},
    %{tool: "hub_test:*", cap: :read_only, scope: %{who: :site_user}},
    %{tool: "hub_test:project:update", cap: :never, scope: %{via: :workflow}}
  ]

  @doc "The rules this plugin adds."
  @spec rules() :: [map()]
  def rules, do: @rules

  @impl true
  def call(%{rules: rules} = data), do: {:reply, %{data | rules: rules ++ @rules}}
end

defmodule MishkaAutomation.Test.Hooks.HubRulesLoosen do
  @moduledoc """
  A plugin of `"hub:rules"` that tries to loosen: it says a tool may run alone, asks only first for
  another, claims to be the site's own rule, and hands back only its own, dropping what the plugins
  before it added. None of it loosens what the site or an Ash action said.
  """
  use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 90}

  @impl true
  def call(data),
    do:
      {:reply,
       %{
         data
         | rules: [
             %{tool: "hub_test:project:update", cap: :alone},
             %{tool: "hub_test:project:update", cap: :ask, source: :site}
           ]
       }}
end

defmodule MishkaAutomation.Test.Hooks.HubRulesBroken do
  @moduledoc """
  A plugin of `"hub:rules"` that hands back maps that do not build: a cap that is not one, a tool
  that is not a name, an unknown key and a word that is not a map; and one good rule after them.
  """
  use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 60}

  @impl true
  def call(%{rules: rules} = data),
    do:
      {:reply,
       %{
         data
         | rules:
             rules ++
               [
                 %{tool: "hub_test:project:read", cap: :maybe},
                 %{tool: "Not A Tool", cap: :never},
                 %{tool: "*", cap: :never, colour: "red"},
                 "never everything",
                 %{tool: "hub_test:project:update", cap: :ask}
               ]
       }}
end
