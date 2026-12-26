# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.InputRulesContractTest do
  @moduledoc """
  A rule about what a tool is handed holds whichever way the call comes
  (`MishkaAutomation.Hub.Rules.called/6`). Every file that calls a tool is here with a case that calls
  it: a value the rules ask about, keep for a person or never allow changes nothing with nobody
  asked, and any other value does its work. The same value the record already has asks too, whatever
  the call sends. A new file that calls a tool fails here until it has one.
  """
  # The test's tools and rules are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua, only: [caller: 3, lua_eval: 2]

  alias MishkaAutomation.AI.StepType.Agent.{Settings, Tools}
  alias MishkaAutomation.Hub.Call
  alias MishkaAutomation.HubDoor
  alias MishkaAutomation.StepType.ToolCall
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaCmsCore.Agent.Actions
  alias MishkaCmsCore.Install.Extensions

  @tool "hub_ledger:entry:update"

  # What runs a tool: the hub's door, the action a tool step runs itself, Ash AI's tool.
  @runs [{:Call, :run}, {:Run, :call}, {:Tools, :execute}]

  @ways %{
    "ai/step_type/agent/tools.ex" => :agent_step,
    "hub/seen.ex" => :door,
    "hub/lua/api.ex" => :lua,
    "resources/__actions/hub_door.ex" => :call_tool,
    "step_type/tool_call.ex" => :tool_step,
    "../mishka_automation_web/hub/tool_try.ex" => :tool_try,
    "../mishka_automation_web/hub/tryout.ex" => :tryout
  }

  # What calls one tool of its own, a read, and never another: its test holds the rules of that tool.
  @one_tool %{"theme/source.ex" => "test/mishka_automation/hub/theme_tools_test.exs"}

  # The kit other extensions test their tools with calls the door itself.
  @kit "test/"

  defmodule Closing do
    @moduledoc "A plugin that keeps closing an entry for a person and never lets one be voided."
    use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 50}

    @impl true
    def call(%{rules: rules} = data) do
      own =
        for {cap, status} <- [person: "closed", never: "void"],
            do: %{tool: "hub_ledger:entry:*", cap: cap, when: %{"status" => [status]}}

      {:reply, %{data | rules: rules ++ own}}
    end
  end

  setup :automation_site

  setup ctx do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    :ok = plug_in("hub:rules", Closing)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    :ok
  end

  test "every file that calls a tool has its case here" do
    root = Path.expand("../../../lib/mishka_automation", __DIR__)

    found =
      for file <- Path.wildcard(Path.join(Path.dirname(root), "**/*.ex")),
          name = Path.relative_to(file, root, force: true),
          not String.starts_with?(name, @kit),
          runs?(file),
          do: name

    assert Enum.sort(found) == Enum.sort(Map.keys(@ways) ++ Map.keys(@one_tool))
    for {_file, test} <- @one_tool, do: assert(File.read!(test) =~ "StandIns.set_tool_policy")
  end

  for {file, way} <- @ways do
    @tag :capture_log
    test "#{way} (#{file})", ctx do
      for status <- ["final", " final ", "closed", "void"] do
        entry = entry!(ctx)
        by(unquote(way), ctx, %{"id" => entry.id, "input" => %{"status" => status}})
        assert {status, stored(entry)} == {status, "draft"}
      end

      entry = entry!(ctx)
      by(unquote(way), ctx, %{"id" => entry.id, "input" => %{"status" => "open"}})
      assert stored(entry) == "open"

      finished = entry!(ctx, "final")
      by(unquote(way), ctx, %{"id" => finished.id, "input" => %{"status" => "open"}})
      assert stored(finished) == "final"
    end
  end

  defp by(:door, ctx, args), do: Call.run(hub(ctx), @tool, args)
  defp by(:tryout, ctx, args), do: Call.run(hub(ctx), @tool, args, tried_on: :hub)
  defp by(:tool_try, ctx, args), do: Call.run(hub(ctx), @tool, args, tried_on: :tool)

  defp by(:call_tool, ctx, args) do
    HubDoor
    |> Ash.ActionInput.for_action(:call_tool, %{name: @tool, arguments: args},
      actor: ctx.admin,
      tenant: ctx.site.id,
      context: %{hub_caller: hub(ctx)}
    )
    |> Ash.run_action()
  end

  defp by(:lua, ctx, %{"id" => id, "input" => %{"status" => status}}) do
    lua_eval(hub(ctx), """
    local answer, refused = hub.call("#{@tool}", {id = "#{id}", input = {status = "#{status}"}})
    return { done = refused == nil }
    """)
  end

  defp by(:tool_step, ctx, %{"id" => id, "input" => input}) do
    {:ok, settings} =
      ToolCall.Settings.builder(%{"tool" => @tool, "args" => Map.put(input, "id", id)})

    ToolCall.run(%{settings: settings, input: %{}}, %{site_id: ctx.site.id, actor: ctx.admin})
  end

  defp by(:agent_step, ctx, args) do
    {:ok, settings} = Settings.builder(%{"prompt" => "x", "tools" => [@tool]})

    context = %{
      site_id: ctx.site.id,
      run_id: Ash.UUID.generate(),
      step_id: "agent",
      actor: ctx.admin,
      origin: %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}
    }

    {:ok, plan} = Tools.plan(settings, context, [], nil)
    [{wire, entry}] = Map.to_list(plan.tools)

    case Tools.decide(%{id: Ash.UUID.generate(), name: wire, arguments: args}, plan) do
      :approve -> Tools.run(plan, entry, args)
      asks_or_denies -> asks_or_denies
    end
  end

  defp hub(ctx), do: caller(ctx.admin, ctx.site.id, read_only: false)

  defp entry!(ctx, status \\ "draft"),
    do:
      Entry
      |> Ash.Changeset.for_create(:create, %{title: "Mine", status: status},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

  defp stored(entry),
    do: Ash.get!(Entry, entry.id, action: :master_read, authorize?: false).status

  # Whether the code of `file` (not its docs) names a function of `@runs`: a call, a capture, or
  # the module and the function handed to a task.
  defp runs?(file) do
    {_code, found?} =
      file
      |> File.read!()
      |> Code.string_to_quoted!()
      |> Macro.prewalk(false, fn node, found? -> {node, found? or named?(node)} end)

    found?
  end

  defp named?({:., _meta, [{:__aliases__, _at, parts}, function]}),
    do: {List.last(parts), function} in @runs

  defp named?({_called, _meta, args}) when is_list(args) do
    args
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.any?(fn
      [{:__aliases__, _at, parts}, function] -> {List.last(parts), function} in @runs
      _other -> false
    end)
  end

  defp named?(_node), do: false
end
