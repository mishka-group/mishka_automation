# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.PackGatesTest do
  @moduledoc """
  The newest gates of a pack and the week of one check (#337), read from the verdicts of live runs:
  each step's work is one gate, a sandbox run is none, and a pack of another name is not counted.
  """
  use MishkaAutomation.Test.Case, async: true

  doctest MishkaAutomation.Evals.PackGates

  alias MishkaAutomation.Evals.{PackGates, Packs}

  @fine ~s(<img src="/a.webp" alt="A mug">)
  @bare ~s(<img src="/a.webp">)

  setup :automation_site

  setup ctx do
    project = create_project!(opts(ctx))
    %{workflow: fn text -> workflow!(ctx, project, text) end}
  end

  defp workflow!(ctx, project, text) do
    draft = %{
      "meta" => %{"name" => "Write it"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "write", "name" => "Write"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "write",
          "type" => "data.transform",
          "name" => "Write",
          "settings" => %{"set" => %{"text" => text}},
          "checks" => [Packs.ref("content", "light")]
        }
      ]
    }

    published_workflow!(%{project_id: project.id, draft: draft}, opts(ctx))
  end

  defp run!(ctx, workflow, sandbox? \\ false) do
    start_run!(%{workflow_id: workflow.id, sandbox: sandbox?}, opts(ctx))
    drain()
  end

  test "the gates of a pack stand oldest first, a try is none, and both packs cost one query",
       ctx do
    fine = ctx.workflow.(@fine)
    bare = ctx.workflow.(@bare)
    run!(ctx, fine)
    run!(ctx, bare)
    run!(ctx, fine, true)

    {read, tables} = queries(fn -> PackGates.last(["content", "cms"], ctx.site.id) end)
    assert %{"content" => %{gates: [:pass, :fail]}, "cms" => %{gates: []}} = read
    assert Enum.uniq(tables) == tables

    assert %{asked: 2, failed: 1, unknown: 0} =
             PackGates.week("content", "Every image has alt text", ctx.site.id)
  end

  test "no pack asks nothing", ctx do
    assert {%{}, []} = queries(fn -> PackGates.last([], ctx.site.id) end)
  end
end
