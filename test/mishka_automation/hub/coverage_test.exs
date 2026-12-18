# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CoverageTest do
  @moduledoc """
  The MCP hub covers the whole CMS (#205): every Ash action of every domain loaded in the suite,
  Automation's, the core's and the builder's, is run by a hub tool or skipped with a reason. A new
  action with neither fails here, named with its resource.
  """
  # The catalogue and the installer's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.Coverage
  alias MishkaAutomation.Test.HubDesk
  alias MishkaAutomation.Test.HubDesk.Ticket

  defmodule DeskActions do
    @moduledoc false
    use MishkaCmsCore.Agent.Actions,
      domains: [MishkaAutomation.Test.HubDesk],
      skip: [{MishkaAutomation.Test.HubDesk.Ticket, [:wipe], "never an agent's"}]
  end

  test "every action of every installed application is a hub tool or skipped with a reason" do
    coverage = Coverage.by_app()

    assert Enum.all?([:mishka_automation, :mishka_cms_core, :mishka_cms_builder], &coverage[&1])

    for {app, counts} <- coverage do
      assert counts.undeclared == [],
             "#{app}: #{length(counts.undeclared)} actions are neither a tool nor skipped with a reason: " <>
               inspect(counts.undeclared)

      assert counts.actions == counts.reached + length(counts.skipped)
    end

    IO.puts("\n" <> Coverage.table(coverage))
  end

  test "an action no tool runs and no skip names is undeclared; a skip keeps its reason" do
    tools = [%{resource: Ticket, action: :open, master_action: nil}]

    assert %{mishka_automation: counts} = Coverage.of([HubDesk], [DeskActions], tools)

    assert counts.reached == 1
    assert counts.skipped == [{Ticket, :wipe, "never an agent's"}]
    assert {Ticket, :escalate} in counts.undeclared
    assert {Ticket, :close_all} in counts.undeclared
    refute {Ticket, :open} in counts.undeclared
    assert counts.actions == 1 + 1 + length(counts.undeclared)
  end

  test "a master's twin a tool runs is reached as its site action is" do
    tools = [%{resource: Ticket, action: nil, master_action: :escalate}]

    %{mishka_automation: counts} = Coverage.of([HubDesk], [DeskActions], tools)

    refute {Ticket, :escalate} in counts.undeclared
  end

  test "the table counts each application and the total" do
    table = Coverage.table(Coverage.of([HubDesk], [DeskActions], []))

    assert table =~ "| mishka_automation |"
    assert table =~ "| **All** |"
  end
end
