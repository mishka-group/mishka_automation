# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CoverageTest do
  @moduledoc """
  The MCP hub covers the whole CMS (#205): every Ash action of every domain loaded in the suite,
  Automation's, the core's and the builder's, is run by a hub tool or skipped with a reason. A new
  action with neither fails here, named with its resource, and so does an admin page of Automation
  that names no tool for its work.
  """
  # The catalogue and the installer's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Catalog, Coverage}
  alias MishkaAutomation.Test.HubDesk
  alias MishkaAutomation.Test.HubDesk.Ticket
  alias MishkaAutomationWeb.SidebarMenu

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

  # Each CMS section the hub promises (#197, #205), by the tool name its tools start with; a
  # section this suite does not load names why and where its own coverage is held.
  @sections %{
    "Workflows" => ["automation:workflow:", "workflows."],
    "Runs" => ["automation:run:", "runs."],
    "Decision cards" => ["automation:wait:"],
    "Connections" => ["automation:connection:"],
    "MCP hub" => ["automation:hub_mcp:", "automation:hub_client:", "automation:hub_rule:"],
    "Automation settings" => ["automation:settings_limits_form:"],
    "Pages" => ["runtime:page:", "runtime:page_draft:"],
    "Media" => ["runtime:media:", "runtime:media_category:"],
    "Layouts and components" => ["runtime:layout:", "runtime:component:"],
    "Sites and site settings" => ["runtime:site:", "runtime:site_setting:"],
    "Redirects and error pages" => ["runtime:redirect:", "runtime:error_page:"],
    "Translations" => ["runtime:translation:"],
    "People and permissions" => ["accounts:user:", "accounts:permission:"],
    "Notifications and mail" => ["notify:notification:", "mail:delivery:"],
    "Page builder" => ["builder:document:", "builder:snippet:", "builder:page_comment:"]
  }
  @elsewhere %{
    "Blog" => "not a dependency here: mishka_blog test/mishka_blog/agent/actions_test.exs",
    "Document" =>
      "not a dependency here: mishka_document test/mishka_document/agent/actions_test.exs",
    "Migration" =>
      "not a dependency here: mishka_cms_migration test/mishka_cms_migration/agent/actions_test.exs",
    "File seller" =>
      "not a dependency here: mishka_file_seller test/mishka_file_seller/agent/actions_test.exs"
  }

  test "every CMS section the hub promises has its tools, or names where it is held" do
    names = Enum.map(Catalog.tools(), & &1.name)

    for {section, prefixes} <- @sections, prefix <- prefixes do
      assert Enum.any?(names, &String.starts_with?(&1, prefix)),
             "#{section}: no hub tool starts with #{prefix}"
    end

    assert MapSet.disjoint?(MapSet.new(Map.keys(@sections)), MapSet.new(Map.keys(@elsewhere)))
  end

  # Each admin page of Automation, by its menu key, with the start of the tool names an agent does
  # its work by. A page with no entry here fails the test below.
  @pages %{
    "automation" => ["automation:workflow:", "automation:run:"],
    "automation.overview" => ["automation:workflow:", "automation:run:"],
    "automation.control_room" => ["automation:run:", "automation:alert:"],
    "automation.workflows" => ["automation:workflow:", "workflows."],
    "automation.workflows.show" => ["automation:workflow:", "automation:trigger:"],
    "automation.workflows.builder" => ["workflows.", "automation:workflow_draft:"],
    "automation.runs" => ["automation:run:", "runs."],
    "automation.runs.show" => ["automation:run:", "automation:step_run:", "automation:receipt:"],
    "automation.templates" => ["automation:saved_template:", "automation:template_feature:"],
    "automation.decisions" => ["automation:wait:"],
    "automation.bots" => ["automation:bot:", "automation:channel_account:"],
    "automation.bot" => ["automation:bot:"],
    "automation.team" => ["automation:bot:"],
    "automation.channel" => ["automation:channel_account:", "automation:channel_room:"],
    "automation.channel.connect" => ["automation:channel_account:"],
    "automation.channel.practice" => ["automation:channel_account:"],
    "automation.agents" => ["automation:coding_task:", "automation:coding_machine:"],
    "automation.agents.job" => ["automation:coding_task:", "automation:coding_message:"],
    "automation.agents.machine" => ["automation:coding_machine:"],
    "automation.library" => ["automation:skill:", "automation:step_type_switch:"],
    "automation.library.step" => ["automation:step_type_field:", "automation:step_type_switch:"],
    "automation.library.tool" => ["automation:tool_change:"],
    "automation.library.skill" => ["automation:skill:"],
    "automation.hub" => ["automation:hub_mcp:", "automation:hub_call:"],
    "automation.hub.clients" => ["automation:hub_client:"],
    "automation.hub.client" => ["automation:hub_client:", "automation:hub_rule:"],
    "automation.hub.server" => ["automation:hub_server:"],
    "automation.hub.site_server" => ["automation:hub_call:"],
    "automation.hub.mcp" => ["automation:hub_mcp:"],
    "automation.knowledge" => ["automation:knowledge_note:", "knowledge."],
    "automation.knowledge.note" => ["automation:knowledge_note:"],
    "automation.eval_suite" => ["automation:eval_suite:", "automation:eval_case:"],
    "automation.checks" => ["automation:knowledge_note:", "automation:wait:"],
    "automation.evals" => ["automation:eval_suite:", "automation:eval_run:"],
    "automation.trust" => ["automation:level_change:", "automation:budget:"],
    "automation.people" => ["automation:project_member:"],
    "automation.people.person" => ["automation:project_member:"],
    "automation.projects" => ["automation:project:"],
    "automation.settings" => ["automation:settings_limits_form:"],
    "automation.settings.connection" => ["automation:connection:"],
    "automation.settings.provider" => ["automation:model_provider:", "automation:model:"],
    "automation.settings.plugin" => ["automation:step_type_switch:"]
  }

  test "every admin page of Automation has the tools that do its work" do
    names = Enum.map(Catalog.tools(), & &1.name)
    keys = SidebarMenu.items() |> Enum.map(& &1.key) |> Enum.uniq() |> Enum.sort()

    assert keys == @pages |> Map.keys() |> Enum.sort()

    missing =
      for {page, prefixes} <- @pages,
          prefix <- prefixes,
          not Enum.any?(names, &String.starts_with?(&1, prefix)),
          do: {page, prefix}

    assert missing == []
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
