# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.ToolLevelTest do
  @moduledoc """
  A level holds a tool by what the tool does, whoever calls it: a "Use a CMS tool" step, an AI step
  and the page of the tool say the same at every level (`MishkaAutomation.Trust.Gate.of_tool/1`).
  Every tool here is set to "Runs alone", so only the level is left to ask.
  """
  # The engine runs: its Jido processes share the sandbox, and the plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.AI.StepType.Agent
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.{HubServer, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.Shown
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaAutomation.Trust.Gate
  alias MishkaCmsCore.Install.Extensions

  @reads "outside:issues:list_issues"
  @changes "runtime:media_category:create"
  @unsure "outside:issues:find_issues"
  @writes "outside:issues:add_issue"
  @deletes "outside:issues:purge"
  @keeps "knowledge.save"

  @runs_from_2 [:waiting, :succeeded, :succeeded, :succeeded]
  @runs_at_4 [:waiting, :waiting, :waiting, :succeeded]

  @tools [
    {@reads, "read", @runs_from_2},
    {@changes, "undo", @runs_from_2},
    {@unsure, "outside", @runs_at_4},
    {@writes, "outside", @runs_at_4},
    {@deletes, "permanent", @runs_at_4},
    {@keeps, "permanent", @runs_at_4}
  ]

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    outside =
      OutsideServer.start!(
        tools: [
          OutsideServer.tool("list_issues", read: true),
          OutsideServer.tool("find_issues", read: true),
          OutsideServer.tool("add_issue"),
          OutsideServer.tool("purge", annotations: %{"destructiveHint" => true})
        ],
        answer: fn name, _args, _headers -> {:ok, "ran " <> name} end
      )

    HubServer
    |> Ash.Changeset.for_create(
      :add,
      %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
      opts(ctx)
    )
    |> Ash.create!()

    drain()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    ctx = %{ctx | admin: admin}
    :ok = OutsideServer.confirm!(@reads, ctx.admin, ctx.site.id)
    for {name, _kind, _states} <- @tools, do: policy!(ctx, name, :alone)

    %{admin: admin, master: create_user_with_permissions!(["*"], [])}
  end

  defp policy!(ctx, name, policy) do
    {:ok, _set} =
      StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name, ctx.site.id), policy)
  end

  defp args(@keeps), do: %{"title" => "About orders", "text" => "They ship on Monday."}
  defp args(@changes), do: %{"name" => "Photos #{System.unique_integer([:positive])}"}
  defp args(_name), do: %{}

  defp use_tool(name, fields \\ %{}),
    do: step("cms.tool_call", %{"tool" => name, "args" => args(name)}, fields)

  defp step(type, settings, fields \\ %{}),
    do:
      Map.merge(
        %{
          "id" => "use",
          "group" => "g",
          "type" => type,
          "name" => "Use",
          "retry" => %{"max_attempts" => 1},
          "settings" => settings
        },
        fields
      )

  defp run!(ctx, actor, step, level),
    do: ctx |> workflow!(actor, step, level) |> run_of!(ctx, actor)

  defp workflow!(ctx, actor, step, level) do
    draft = %{
      "meta" => %{"name" => "Use a tool"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [step]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx, actor))
    |> at_level!(level)
  end

  defp run_of!(workflow, ctx, actor) do
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx, actor))
    drain()
    read!(ctx, run)
  end

  defp read!(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp cards(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
    |> Ash.read!(opts(ctx))
  end

  # What an AI step at `level` does with a call of the tool `name`.
  defp agent(ctx, actor, name, level) do
    {plan, call} = planned(ctx, actor, name, level)

    case Agent.Tools.decide(call, plan) do
      :ask -> :waiting
      :approve -> :succeeded
    end
  end

  # The tools of an AI step's turn, and a call of `name` in it (nil when it is not offered).
  defp planned(ctx, actor, name, level) do
    {:ok, plan} =
      Agent.Tools.plan(
        %{tools: [name], ask_before: [], max_tool_calls: 9},
        %{
          actor: actor,
          site_id: ctx.site.id,
          level: level,
          origin: %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}
        },
        [],
        nil
      )

    call =
      for {wire, _entry} <- plan.tools,
          do: %{id: Ash.UUID.generate(), name: wire, arguments: args(name)}

    {plan, List.first(call)}
  end

  defp called?(name) do
    remote = name |> String.split(":") |> List.last()

    receive do
      {:outside_server, _port, %{method: "tools/call", params: %{"name" => ^remote}}} -> true
    after
      0 -> false
    end
  end

  defp page(ctx, actor, name) do
    %{levels: levels} =
      ctx.site.id |> Rules.of() |> Rules.here(Tools.of(name, ctx.site.id), actor)

    Enum.map(levels, &if(&1 == :ask, do: :waiting, else: :succeeded))
  end

  for {name, kind, states} <- @tools, who <- [:admin, :master] do
    test "#{name} is held by what it does, in a step, an AI step and on its page, for the #{who}",
         ctx do
      actor = ctx[unquote(who)]
      name = unquote(name)

      assert Gate.kind(Gate.of(use_tool(name), ctx.site.id)) == unquote(kind)
      assert Gate.kind(Gate.of_tool(Tools.of(name, ctx.site.id))) == unquote(kind)

      ran =
        for level <- 1..4 do
          run = run!(ctx, actor, use_tool(name), level)
          if name =~ "outside:", do: assert(called?(name) == (run.state == :succeeded))
          assert length(cards(ctx, run)) == if(run.state == :waiting, do: 1, else: 0)
          run.state
        end

      assert ran == unquote(states)
      assert Enum.map(1..4, &agent(ctx, actor, name, &1)) == unquote(states)
      assert page(ctx, actor, name) == unquote(states)
    end
  end

  test "one card shows what an outside tool is handed and its one yes calls it, whichever asks",
       ctx do
    for policy <- [:alone, :ask] do
      policy!(ctx, @writes, policy)
      run = run!(ctx, ctx.admin, use_tool(@writes), 2)

      assert [%{purpose: :level_gate, state: :open} = card] = cards(ctx, run)
      assert unmarked(card.title) =~ "Let this workflow use"
      refute called?(@writes)

      MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
      drain()

      assert read!(ctx, run).state == :succeeded
      assert [_one] = cards(ctx, run)
      assert called?(@writes)
      refute called?(@writes)
    end
  end

  for {name, change, why} <- [
        {"set to Never", :never, "This tool never runs from a workflow on this site."},
        {"that is off", :off, "This tool is off."},
        {"that is gone", :gone, "No installed extension has the tool"}
      ],
      {fields, level} <- [{%{}, 1}, {%{"review" => "before"}, 4}] do
    test "nobody is asked about a tool #{name}, at level #{level} with #{inspect(fields)}", ctx do
      step = use_tool(@writes, unquote(Macro.escape(fields)))
      workflow = workflow!(ctx, ctx.admin, step, unquote(level))
      changed!(ctx, @writes, unquote(change))

      run = run_of!(workflow, ctx, ctx.admin)

      assert run.state == :failed
      assert unmarked(run.error) =~ unquote(why)
      assert cards(ctx, run) == []
      refute called?(@writes)
    end
  end

  test "a tool set to Never while its card waits is refused after the yes, and one yes is all",
       ctx do
    run = run!(ctx, ctx.admin, use_tool(@writes), 1)
    assert [card] = cards(ctx, run)

    policy!(ctx, @writes, :never)
    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()

    assert %{state: :failed, error: error} = read!(ctx, run)
    assert error =~ "never runs from a workflow"
    refute called?(@writes)
  end

  for change <- [:never, :off] do
    test "an AI step asks nobody about a tool made #{change} after its turn began", ctx do
      {plan, call} = planned(ctx, ctx.admin, @writes, 1)
      assert Agent.Tools.decide(call, plan) == :ask

      changed!(ctx, @writes, unquote(change))

      refute Agent.Tools.decide(%{call | id: Ash.UUID.generate()}, plan) == :ask
      assert {again, _call} = planned(ctx, ctx.admin, @writes, 1)
      assert again.tools == %{}
    end
  end

  defp changed!(ctx, name, :never), do: policy!(ctx, name, :never)

  defp changed!(ctx, name, :off) do
    {:ok, _off} =
      StandIns.set_tool(ctx.admin, ctx.site.id, Tools.of(name, ctx.site.id), false)
  end

  defp changed!(ctx, _name, :gone),
    do:
      HubServer
      |> Ash.read_one!(opts(ctx))
      |> Ash.update!(%{why: "Not used any more"}, opts(ctx) ++ [action: :remove])

  test "a read a person took back is held again", ctx do
    assert run!(ctx, ctx.admin, use_tool(@reads), 2).state == :succeeded

    :ok =
      MishkaAutomationWeb.Library.ToolChanges.reads(
        ctx.admin,
        ctx.site.id,
        Tools.of(@reads, ctx.site.id),
        false
      )

    assert run!(ctx, ctx.admin, use_tool(@reads), 2).state == :waiting
  end

  test "a step set stricter than its tool is held as it says, never looser", ctx do
    stricter = use_tool(@reads, %{"effect" => "outside"})
    looser = use_tool(@deletes, %{"effect" => "undoable"})

    assert run!(ctx, ctx.admin, stricter, 2).state == :waiting
    assert run!(ctx, ctx.admin, looser, 2).state == :waiting
  end

  test "a plugin's step type that says nothing of its steps is held by its own effect", ctx do
    refute {:effect_of, 2} in Shown.module_info(:exports)
    :ok = plug_in(:step_types, Shown)
    :persistent_term.put(Shown, self())

    for {level, state} <- Enum.zip(1..4, @runs_at_4) do
      assert run!(ctx, ctx.admin, step("test.shown", %{"what" => "it"}), level).state == state
    end
  end

  test "a Lua script reaches no tool of the hub, and a note it keeps is held as Keep a note is",
       ctx do
    code = ~s|assert(hub == nil and cms == nil)
      return assert(knowledge.save({ title = "About orders", text = "They ship on Monday." }))|

    note = %{"title" => "About orders", "text" => "They ship on Monday."}

    for step <- [step("script.lua", %{"code" => code}), step("knowledge.save", note)],
        {level, state} <- Enum.zip(1..4, @runs_from_2) do
      assert run!(ctx, ctx.admin, step, level).state == state
    end
  end

  test "reading what a step does asks the database only for a tool of an outside server", ctx do
    count = fn name -> queries(fn -> Gate.of(use_tool(name), ctx.site.id) end) |> elem(1) end

    assert count.(@changes) == []
    assert count.(@writes) == ["mishka_automation_hub_servers"]
  end
end
