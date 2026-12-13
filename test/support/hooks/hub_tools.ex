# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.HubOperations do
  @moduledoc """
  A test extension's operations on the core's `agent:operations` event, each needing the project
  area: a read, a create, an update and a destroy of `MishkaAutomation.Project`.
  """
  use MishkaCmsCore.Agent.Operation

  alias MishkaAutomation.Project
  alias MishkaCmsCore.Agent.Operation

  @area ["admin:dashboard:automation:project", "admin:api:automation:project"]

  @impl MishkaCmsCore.Agent.Operation
  def operations do
    for {name, action} <- [read: :read, create: :create, update: :update, destroy: :destroy] do
      Operation.new!(%{
        name: "hub_test:project:#{name}",
        resource: Project,
        action: action,
        visibility: @area,
        description: "#{name} a project of the hub's test",
        stages: [:dispatched, :action_committed],
        required: [:action_committed]
      })
    end
  end
end

defmodule MishkaAutomation.Test.Hooks.HubTools do
  @moduledoc """
  A test extension's `"hub:tools"` plugin, written with plain maps as a package that does not
  depend on Automation would: a new tool open to every signed-in user of a site, facts about an
  operation's tool, and one entry with no action, which the hub drops.
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 50}

  @impl true
  def call(%{tools: tools} = data), do: {:reply, %{data | tools: tools ++ tools()}}

  @doc "What it declares."
  @spec tools() :: [map()]
  def tools,
    do: [
      %{
        name: "hub_test.my_projects",
        resource: MishkaAutomation.Project,
        action: :read,
        group: "account",
        open_to: :site_user,
        summary: "The projects you may see"
      },
      %{name: "hub_test:project:read", group: "content"}
    ]
end

defmodule MishkaAutomation.Test.Hooks.HubBrokenTools do
  @moduledoc "A `\"hub:tools\"` plugin whose one entry names no action: the hub drops it."
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 60}

  @impl true
  def call(%{tools: tools} = data),
    do:
      {:reply,
       %{data | tools: tools ++ [%{name: "hub_test.broken", resource: MishkaAutomation.Project}]}}
end

defmodule MishkaAutomation.Test.Hooks.HubRefusingCheck do
  @moduledoc "A `\"hub:checks\"` plugin that refuses every call whose input's name or language is `blocked`."
  use MishkaInstaller.Event.Hook, event: "hub:checks", initial: %{priority: 50}

  @impl true
  def call(%{args: %{"input" => %{"name" => "blocked"}}} = data),
    do: {:reply, %{data | refused: "This name is blocked on this site."}}

  def call(%{args: %{"input" => %{"language" => "blocked"}}} = data),
    do: {:reply, %{data | refused: "This name is blocked on this site."}}

  def call(data), do: {:reply, data}
end

defmodule MishkaAutomation.Test.Hooks.HubSink do
  @moduledoc """
  A `\"hub:call_sinks\"` plugin that hands every written call to the process registered as
  `:hub_sink_test`, when there is one.
  """
  use MishkaInstaller.Event.Hook, event: "hub:call_sinks", initial: %{priority: 50}

  @impl true
  def call(%{call: call} = data) do
    case Process.whereis(:hub_sink_test) do
      nil -> :ok
      pid -> send(pid, {:hub_sink, call})
    end

    {:reply, data}
  end
end

defmodule MishkaAutomation.Test.Hooks.HubAskingCheck do
  @moduledoc "A `\"hub:checks\"` plugin that asks a person first for every call."
  use MishkaInstaller.Event.Hook, event: "hub:checks", initial: %{priority: 55}

  @impl true
  def call(data), do: {:reply, %{data | ask: true}}
end
