# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RuleNamesTest do
  @moduledoc """
  A rule on an act holds for every name of it (#302): the hub's tools, the step types and the script
  functions of the suite are walked, and one that does what another does under a second name fails
  here until it is in `MishkaAutomation.Hub.Rules.Names` or named below with its reason. Then the
  three places a person rules on a tool ("Never allowed", the hub's rules, the Library's choice)
  read the same table.
  """
  # The catalogue, the plugins and the kept rules are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua

  alias MishkaAutomation.{BlockRule, Plugins, Script, Tools}
  alias MishkaAutomation.Hub.{Call, Catalog, Rule, Rules}
  alias MishkaAutomation.Hub.Rules.Names
  alias MishkaAutomation.Settings.StandIns

  @starts ["runs.start", "automation:run:start", "flow.subflow"]
  @reads ["workflows.list", "workflows.read", "automation:workflow:list"]
  @why "A person does this."

  # Names of a shared action that are an act of their own.
  @apart %{
    "workflows.dry_run" => "a try in the sandbox, not a start",
    "workflows.try" => "a try in the sandbox, not a start"
  }

  # What a step type does that no tool of the hub does.
  @own_steps %{
    "approval" => "asks a person inside its run",
    "question" => "asks a person inside its run",
    "caught" => "the flow of its own run",
    "condition" => "the flow of its own run",
    "delay" => "the flow of its own run",
    "fan_out" => "the flow of its own run",
    "for_each" => "the flow of its own run",
    "join" => "the flow of its own run",
    "recover" => "the flow of its own run",
    "signal" => "waits for a signal in its own run",
    "flow.log" => "writes the log of its own run",
    "flow.answer" => "says what its own run answers; runs.answer only reads it",
    "data.transform" => "works on its run's data",
    "script.lua" => "runs code, each function of it ruled on by its own name",
    "cms.tool_call" => "calls a tool, ruled on by the tool's own name",
    "agent.session" => "gives a task to a paired machine; tasks.claim takes it there",
    "team.give" => "puts work before a team's lead; no tool does",
    "github.pull_request" => "opens a pull request outside; no tool does",
    "github.open_work" => "reads what is open on GitHub; no tool does",
    "github.issue" => "reads an issue on GitHub; no tool does",
    "github.flaky_tests" => "reads the builds on GitHub; no tool does",
    "github.new_issue" => "reads an issue on GitHub and counts it; no tool does",
    "github.held_issues" => "lets the issues a day's limit held go on; no tool does",
    "github.pull_news" => "reads a comment or failed jobs on GitHub; no tool does",
    "http" => "calls a service outside; no tool does",
    "health_check" => "calls a service outside; no tool does",
    "cms.notify" => "sends; a tool only reads or clears notifications",
    "cms.send_email" => "sends the workflow's email; a tool reads the record or sends a test",
    "cms.send_message" => "sends to a channel; no tool does",
    "discord.send_message" => "sends to a chat; no tool does",
    "slack.send_message" => "sends to a chat; no tool does",
    "telegram.send_message" => "sends to a chat; no tool does",
    "ai.agent" => "asks a model, each tool of it ruled on by its own name",
    "ai.answer" => "asks a model; knowledge.ask only hands on the sources",
    "ai.classify" => "asks a model; no tool does",
    "ai.compare" => "asks a model; no tool does",
    "ai.extract" => "asks a model; no tool does",
    "ai.generate" => "asks a model; no tool does"
  }

  # What a script function does that no tool of the hub does.
  @own_functions %{
    "input" => "reads its own step",
    "settings" => "reads its own step",
    "log" => "writes its own step's log"
  }

  defp named, do: List.flatten(Names.acts())
  defp tool_names, do: Enum.map(Catalog.tools(), & &1.name)

  defp undecided(names, own),
    do: Enum.reject(names, &(&1 in named() or &1 in tool_names() or is_map_key(own, &1)))

  describe "every second name of an act is decided on" do
    test "two tools that run one action are one act, or are named apart with a reason" do
      shared =
        for(
          %{name: name, resource: resource} = tool <- Catalog.tools(),
          action = tool.action || tool.master_action,
          not is_map_key(@apart, name),
          do: {{resource, action}, name}
        )
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Enum.filter(fn {_action, names} -> match?([_, _ | _], names) end)

      assert {_action, _names} =
               List.keyfind(shared, {MishkaAutomation.Run, :start}, 0)

      for {{resource, action}, [first | _] = names} <- shared do
        assert names -- Names.of(first) == [],
               "#{inspect(resource)} #{inspect(action)} has the names #{Enum.join(names, ", ")}: " <>
                 "put them in MishkaAutomation.Hub.Rules.Names, or in @apart here with a reason"
      end
    end

    test "a step type is an act of the table, a tool's own name, or no tool's work" do
      types =
        for %{key: key, module: module} <- Plugins.infos(:step_types),
            Application.get_application(module) == :mishka_automation,
            not String.starts_with?(inspect(module), "MishkaAutomation.Test."),
            do: key

      assert "flow.subflow" in types

      assert undecided(types, @own_steps) == [],
             "Does a tool of the hub do what this step type does? Then put both in " <>
               "MishkaAutomation.Hub.Rules.Names; if none does, name it in @own_steps with a reason"

      assert Map.keys(@own_steps) -- types == []
    end

    test "a script function is an act of the table, a tool's own name, or no tool's work" do
      functions = Script.Help.callable(:script, nil)

      assert "automation.workflows.list" in functions
      assert undecided(functions, @own_functions) == []
      assert Map.keys(@own_functions) -- functions == []
    end

    test "each name of the table is a tool, a step type or a script function that is there" do
      there =
        tool_names() ++
          Enum.map(Plugins.infos(:step_types), & &1.key) ++ Script.Help.callable(:script, nil)

      assert named() -- there == []
      assert Enum.uniq(named()) == named()
      apart = Map.keys(@apart)
      assert Enum.all?(apart, &(&1 in there and Names.of(&1) -- apart == []))
    end
  end

  test "of/1 answers every name, the asked one first, and beside/1 the ones a rule does not name" do
    for name <- @starts, do: assert(Enum.sort(Names.of(name)) == Enum.sort(@starts))
    assert [first | _] = Names.of("flow.subflow")
    assert first == "flow.subflow"
    assert Names.of("blog:blog_post:destroy") == ["blog:blog_post:destroy"]

    assert Names.beside(&(&1 == "runs.start")) == @starts -- ["runs.start"]
    assert Names.beside(&(&1 in @starts)) == []
    assert Names.beside(&(&1 == "http")) == []
  end

  describe "a pattern" do
    test "of a Never allowed rule stops the act by any name, one name or a *" do
      for rule <- @starts, name <- @starts, do: assert(BlockRule.blocks?(rule, name))

      assert BlockRule.blocks?("automation:run:*", "flow.subflow")
      assert BlockRule.blocks?("flow.*", "runs.start")
      refute BlockRule.blocks?("runs.start", "workflows.dry_run")
      refute BlockRule.blocks?("runs.start", "automation:run:start_from")
      refute BlockRule.blocks?("runs.start", "runs.read")

      assert BlockRule.beside("runs.start") == ["automation:run:start", "flow.subflow"]
      assert BlockRule.beside("http") == []
    end

    test "of a hub rule covers the act by any name, and keeps its risks" do
      {:ok, rule} = Rule.builder(%{tool: "runs.start", cap: :never})
      assert Rule.covers?(rule, "automation:run:start", :change)
      refute Rule.covers?(rule, "workflows.dry_run", :change)

      {:ok, reads} = Rule.builder(%{tool: "workflows.*", cap: :never, risks: [:read]})
      assert Rule.covers?(reads, "automation:workflow:list", :read)
      refute Rule.covers?(reads, "automation:workflow:list", :change)
    end
  end

  describe "on a site" do
    setup :automation_site

    setup ctx do
      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    end

    defp of_run(user, site) do
      caller(user, site.id,
        read_only: false,
        origin: %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}
      )
    end

    defp script(ctx, code),
      do:
        Script.run(code,
          site_id: ctx.site.id,
          actor: ctx.admin,
          run_id: Ash.UUID.generate(),
          step_id: "s"
        )

    test "a Never allowed rule on one name stops the others at the door, for an admin and a master",
         ctx do
      master = create_user_with_permissions!(["*"], [])
      {:ok, _rule} = MishkaAutomation.block_step("automation:workflow:list", @why, opts(ctx))

      for user <- [ctx.admin, master], name <- @reads do
        assert {:refused, {:blocked, sentence}} = Call.run(of_run(user, ctx.site), name, %{})
        assert sentence =~ name
        assert sentence =~ @why
      end

      assert {:ok, _workflows} =
               Call.run(caller(ctx.admin, ctx.site.id, read_only: false), "workflows.list", %{})
    end

    test "a script that calls a second name is refused before it runs, with the rule's why",
         ctx do
      code = "local rows = automation.workflows.list({ limit = 1 }) return { ok = rows ~= nil }"
      assert {:ok, %{result: %{"ok" => true}}} = script(ctx, code)

      {:ok, _rule} = MishkaAutomation.block_step("workflows.read", @why, opts(ctx))

      assert {:error, %{reason: :refused, message: said}} = script(ctx, code)
      assert said =~ "never allows a workflow to use automation.workflows.list"
      assert said =~ @why
      refute Script.retry?(%{reason: :refused})

      assert {:ok, %{result: %{"gone" => true}}} =
               script(ctx, ~s(local all = automation.workflows return { gone = all == nil }))

      assert {:ok, %{result: %{"ok" => true}}} =
               script(ctx, "return { ok = automation.runs.list({ limit = 1 }) ~= nil }")

      refute "automation.workflows.list" in Script.Help.callable(:script, ctx.site.id)
      assert "automation.runs.list" in Script.Help.callable(:script, ctx.site.id)
    end

    test "a script asks for the rules once, and a later one for none", ctx do
      code = "return { ok = true }"
      {_first, _tables} = queries(fn -> script(ctx, code) end)
      {_later, tables} = queries(fn -> script(ctx, code) end)

      refute "mishka_automation_block_rules" in tables
    end

    test "the Library's choice for one name is the choice of all, and following again takes all back",
         ctx do
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool("runs.start"), :never)
      rules = Rules.of(ctx.site.id)

      for name <- ["runs.start", "automation:run:start"],
          do: assert(%Rule{cap: :never} = Rules.verdict(rules, tool(name), nil))

      assert %Rule{cap: :alone} = Rules.verdict(rules, tool("workflows.dry_run"), nil)
      assert StandIns.own_tool_policy(ctx.site.id, "automation:run:start") == :never

      {:ok, _set} =
        StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool("automation:run:start"), nil)

      assert StandIns.tool_policies(ctx.site.id) == %{}
    end

    test "a tool turned off is off by every name, and on again by any", ctx do
      {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, tool("workflows.list"), false)

      off = StandIns.tools_off(ctx.site.id)
      assert Enum.all?(@reads, &(&1 in off))

      {:ok, _set} =
        StandIns.set_tool(ctx.admin, ctx.site.id, tool("automation:workflow:list"), true)

      assert Enum.empty?(StandIns.tools_off(ctx.site.id))
    end

    defp tool(name), do: Tools.of(name, nil)
  end
end
