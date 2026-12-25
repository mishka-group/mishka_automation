# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.PromptsTest do
  @moduledoc """
  The versions of a step's prompt (#339), read from the workflow's own versions: which of them count,
  what each changed, how many runs used it, and where a draft stands with its examples.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals, only: [tried!: 1]
  import MishkaAutomation.Test.Titles, only: [answers!: 3, draft: 2, ready!: 1, titles!: 3]

  alias MishkaAutomation.Learning.Prompts

  @first "A title about {{input.about}}"
  @second @first <> "\nTwo words at most."

  setup :automation_site

  setup ctx do
    ctx = ready!(ctx)
    {workflow, suite} = titles!(ctx, "Titles", 12)
    Map.merge(ctx, %{workflow: workflow, suite: suite})
  end

  defp mine(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp saved!(ctx, settings, meta \\ %{}) do
    draft = "Titles" |> draft(settings) |> Map.update!("meta", &Map.merge(&1, meta))
    current(ctx) |> MishkaAutomation.save_draft!(draft, mine(ctx))
  end

  defp published!(ctx, settings, meta \\ %{}) do
    ctx
    |> saved!(settings, meta)
    |> Ash.Changeset.for_update(:publish, %{unchecked: true}, mine(ctx))
    |> Ash.update!()
  end

  defp current(ctx) do
    [prompt] = Prompts.prompts(ctx.admin)
    Prompts.workflow(prompt, ctx.admin)
  end

  defp versions(ctx, limit \\ 10), do: ctx |> current() |> Prompts.versions("write", limit)

  test "a version counts only when the step asks something else; it says what it added", ctx do
    assert [%{step_id: "write", step: "Write a title", workflow: "Titles"}] =
             Prompts.prompts(ctx.admin)

    assert {[%{number: 1, state: :live, change: nil, runs: 0}], false} = versions(ctx)

    published!(ctx, %{}, %{"description" => "Titles of the shop"})
    assert {[%{number: 1, state: :live}], false} = versions(ctx)

    published!(ctx, %{"prompt" => @second, "effort" => "low"})
    start_run!(%{workflow_id: ctx.workflow.id, sandbox: false}, mine(ctx))

    assert {[now, before], false} = versions(ctx)
    assert %{number: 3, state: :live, runs: 1, change: change, next: nil} = now
    assert %{lines: [ins: "Two words at most."], others: [effort]} = change
    assert effort =~ "How hard"
    assert to_string(now.by.email) == to_string(ctx.admin.email)
    assert %{number: 1, state: :replaced, next: 3, replaced_at: %DateTime{}} = before
    assert {[%{number: 3}], true} = versions(ctx, 1)
  end

  test "a draft is the newest version, and its examples decide where it stands", ctx do
    saved!(ctx, %{"prompt" => @second})

    assert {[%{number: 2, state: :draft, evals: nil, change: %{lines: [ins: _line]}}, live],
            false} =
             versions(ctx)

    assert %{number: 1, state: :live} = live

    # With the new line every title is long, so it breaks what the live version got right.
    answers!(ctx, 24, &(&1 =~ "Two words at most"))
    {:ok, _asked} = MishkaAutomation.Scope.update(ctx.suite, :ask, %{draft: true}, ctx.admin)
    assert {[%{state: :examples}, _live], false} = versions(ctx)
    tried!(ctx.suite)

    assert {[%{state: :stopped, evals: %{"passing" => 0, "cases" => 12}, why: [_why | _]}, _live],
            false} = versions(ctx)
  end

  test "another site's person is offered no prompt and reads no workflow of it", ctx do
    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    assert Prompts.prompts(stranger) == []
    assert ctx.admin |> Prompts.prompts() |> hd() |> Prompts.workflow(stranger) == nil
  end
end
