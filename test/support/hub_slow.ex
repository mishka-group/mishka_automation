# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubSlow do
  @moduledoc """
  A test extension whose one tool writes a mark and then waits to be let go, so a test can stop a
  Lua script between a tool's write and the end of its call. The test that waits names itself
  with `waiter/1`; the action tells it `{:marked, pid}` once the mark is kept and waits for
  `:go` sent to that pid. Kept in ETS, so the suite needs no table.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.HubSlow.Mark
  end

  @waiter {__MODULE__, :waiter}

  @doc "Names `pid` as the process the action tells and waits on."
  @spec waiter(pid()) :: :ok
  def waiter(pid), do: :persistent_term.put(@waiter, pid)

  @doc "The process `waiter/1` named."
  @spec waiter() :: pid()
  def waiter, do: :persistent_term.get(@waiter)
end

defmodule MishkaAutomation.Test.HubSlow.Mark do
  @moduledoc "A mark the tool `hub_test.slow_mark` writes before it waits (`MishkaAutomation.Test.HubSlow`)."
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubSlow,
    otp_app: :mishka_automation_hub_slow,
    data_layer: Ash.DataLayer.Ets

  actions do
    defaults [:read]

    create :mark do
      accept [:name]

      change after_action(fn _changeset, mark, _context ->
               send(MishkaAutomation.Test.HubSlow.waiter(), {:marked, self()})

               receive do
                 :go -> {:ok, mark}
               end
             end)
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :name, :string, public?: true
  end
end

defmodule MishkaAutomation.Test.Hooks.HubSlowTools do
  @moduledoc """
  The test extension's `"hub:tools"` plugin: `hub_test.slow_mark`, the mark of
  `MishkaAutomation.Test.HubSlow.Mark` in the `dev` group, open to every signed-in user of a site
  and run without asking.
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 71}

  @impl true
  def call(%{tools: tools} = data),
    do:
      {:reply,
       %{
         data
         | tools:
             tools ++
               [
                 %{
                   name: "hub_test.slow_mark",
                   resource: MishkaAutomation.Test.HubSlow.Mark,
                   action: :mark,
                   group: "dev",
                   open_to: :site_user,
                   default: :alone,
                   summary: "Writes a mark, then waits to be let go"
                 }
               ]
       }}
end
