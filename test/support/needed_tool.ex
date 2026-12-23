# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.NeededTool do
  @moduledoc """
  A live workflow that cannot run without a tool (#348), its starts, and the tool turned off and on, for
  the tests of the engine and of the pages. A `ctx` holds the `:site`, `:admin` and `:project` of
  `automation_site/1`; `workflow!/3` adds the `:workflow` and its webhook `:trigger`.
  """

  import MishkaAutomation.Test.Factory

  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Library.ToolChanges
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Test.Installer

  @create "automation_test:project:create"
  @rule %{"kind" => "condition", "condition" => %{"value" => "input.spam", "is" => "not_empty"}}

  @doc "The tool the workflows need."
  def tool_name, do: @create

  @doc "A setup: the tool is installed and runs alone on the site."
  def needed_tool(ctx) do
    Installer.register!(MishkaAutomation.Test.Hooks.Tools, Operation.event())
    :ok = ToolChanges.policy(ctx.admin, ctx.site.id, tool(ctx), :ask, :alone, "Safe.")
    :ok
  end

  def tool(ctx), do: Tools.of(@create, ctx.site.id)

  def off!(ctx, reason \\ "Wrong projects were made."),
    do: :ok = ToolChanges.switch(ctx.admin, ctx.site.id, tool(ctx), false, reason)

  def on!(ctx),
    do: :ok = ToolChanges.switch(ctx.admin, ctx.site.id, tool(ctx), true, "Fixed.")

  @doc "Log, then make a project with the tool: every way needs it."
  def in_a_row, do: draft(["log", "make"], [%{"from" => "log", "to" => "make"}])

  @doc "An order with `spam` makes a project; any other only logs."
  def on_one_way do
    draft(["first", "make", "log"], [
      Map.merge(%{"from" => "first", "to" => "make"}, @rule),
      %{"from" => "first", "to" => "log"}
    ])
  end

  @doc "A draft of the steps `ids`: `make` calls the tool, the others log."
  def draft(ids, pipes) do
    %{
      "meta" => %{"name" => "Orders"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(id <- ids, do: %{"key" => id, "name" => id}),
      "steps" => for(id <- ids, do: drawn(id)),
      "pipes" => pipes
    }
  end

  defp drawn("make") do
    args = %{"name" => "Order {{input.order}}"}
    step("make", "cms.tool_call", %{"tool" => @create, "args" => args})
  end

  defp drawn(id), do: step(id, "flow.log", %{"message" => "Order {{input.order}}"})

  @doc "One step in a group of its own name."
  def step(id, type, settings),
    do: %{
      "id" => id,
      "group" => id,
      "type" => type,
      "name" => String.capitalize(id),
      "retry" => %{"max_attempts" => 1},
      "settings" => settings
    }

  @doc "`ctx` with `draft` published as \"Orders\" at level 4, and a webhook that starts it."
  def workflow!(ctx, draft, webhook \\ %{}, name \\ "Orders") do
    workflow =
      %{project_id: ctx.project.id, draft: put_in(draft, ["meta", "name"], name), name: name}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    trigger =
      MishkaAutomation.add_trigger!(
        %{
          workflow_id: workflow.id,
          type: "webhook",
          settings: Map.merge(%{"verify" => "hmac_sha256"}, webhook)
        },
        opts(ctx)
      )

    Map.merge(ctx, %{workflow: workflow, trigger: trigger})
  end

  @doc "The webhook's call `number`, as the door fires it; answers its signal."
  def order(ctx, number, more \\ %{}) do
    {:ok, signal} =
      MishkaAutomation.fire_trigger(
        ctx.trigger,
        %{payload: Map.merge(%{"order" => number}, more), event_id: "order-#{number}"},
        tenant: ctx.site.id,
        context: %{private: %{ash_oban?: true}}
      )

    signal
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]
end
