# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.CheckHealthTest do
  @moduledoc """
  How each check of the packs did in the last 30 days, and which need a look (#420), from real runs.
  """
  # `queries/1` and the hooks are global, and the limits stand in the app's config.
  use MishkaAutomation.Test.Case, async: false

  doctest MishkaAutomation.Evals.CheckHealth

  alias MishkaAutomation.Evals.{CheckHealth, Packs}
  alias MishkaAutomation.{Finding, Scope}

  @bare ~s(<img src="/a.webp">)

  setup :automation_site

  setup ctx do
    project = create_project!(opts(ctx))
    %{workflow: workflow!(ctx, project)}
  end

  defp workflow!(ctx, project) do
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
          "settings" => %{"set" => %{"text" => @bare}},
          "checks" => [Packs.ref("content", "light")]
        }
      ]
    }

    published_workflow!(%{project_id: project.id, draft: draft}, opts(ctx))
  end

  defp run!(ctx, sandbox? \\ false) do
    start_run!(%{workflow_id: ctx.workflow.id, sandbox: sandbox?}, opts(ctx))
    drain()
  end

  defp limits!(limits) do
    Application.put_env(:mishka_automation, CheckHealth, limits)
    on_exit(fn -> Application.delete_env(:mishka_automation, CheckHealth) end)
  end

  test "each check has its own numbers, a try is none, and a person's word counts", ctx do
    for _ <- 1..2, do: run!(ctx)
    run!(ctx, true)
    [finding | _more] = Ash.read!(Finding, opts(ctx))
    {:ok, _known} = Scope.update(finding, :know, %{why: "An old page."}, ctx.admin)

    month = CheckHealth.month(Packs.all(ctx.site.id), ctx.site.id)

    assert %{asked: 2, failed: 2, repaired: 0, unknown: 0, found: 2, overruled: 1} =
             month[{"content", "text.alt_text"}]

    assert %{asked: 2, failed: 0, found: 0} = month[{"content", "text.links"}]
    assert %{asked: 0, cost: nil, ms: 0} = month[{"content", "text.spelling"}]
  end

  test "it is two reads, however many checks there are", ctx do
    packs = Packs.all(ctx.site.id)
    {_month, tables} = queries(fn -> CheckHealth.month(packs, ctx.site.id) end)
    assert Enum.sort(tables) == ["mishka_automation_findings", "mishka_automation_step_checks"]
    assert {%{}, []} = queries(fn -> CheckHealth.month([], ctx.site.id) end)
  end

  test "what needs a look stands by what weighs most, none of a pack that is off", ctx do
    for _ <- 1..2, do: run!(ctx)
    limits!(findings: 1, overruled_share: 0.5, never_asked: 2)

    for finding <- Ash.read!(Finding, opts(ctx)),
        do: {:ok, _} = Scope.update(finding, :know, %{why: "An old page."}, ctx.admin)

    care = fn ->
      packs = Packs.all(ctx.site.id)
      month = CheckHealth.month(packs, ctx.site.id)
      for %{check: check, flag: flag} <- CheckHealth.care(packs, month, %{}), do: {check.id, flag}
    end

    assert [{"text.alt_text", :overruled} | others] = care.()
    assert {"text.links", :never_fails} in others

    {:ok, pack} = Packs.row("content", ctx.admin)
    given = %{check_id: "text.alt_text", when_fails: :note, reason: "Old pages."}
    {:ok, pack} = Scope.update(pack, :set_check, given, ctx.admin)
    refute List.keymember?(care.(), "text.alt_text", 0)

    {:ok, pack} = Scope.update(pack, :ask_switch_off, %{reason: "It moves."}, ctx.admin)
    Ash.update!(pack, %{check_id: "*", yes: true}, action: :check_agreed, authorize?: false)
    assert care.() == []
  end
end
