# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsPageTest do
  @moduledoc """
  A site with Knowledge and the template "A URL to a draft blog post, with approval" opens Evals
  (#329): two rows, Knowledge search with its last run's numbers and the workflow with no example
  yet. With every model provider turned off the workflow's row says it is not checked and why, and
  the workflow deleted takes its row along.

  The page serves `localhost`, which the node caches, so this module runs on its own
  (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [index!: 1]
  import MishkaAutomation.Test.KnowledgeEval, only: [case!: 3, suite!: 2, run!: 1]
  import MishkaAutomation.Test.UrlToDraft, only: [made!: 1, models!: 2]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.ModelProvider
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomationWeb.Routes

  setup :set_req_test_to_shared

  setup ctx do
    BlogDesk.install!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: ctx.site.id
      )

    models!(ctx.site, admin)
    note = note!(ctx, title: "Refund policy", text: "A refund is paid within fourteen days.")
    index!(ctx.site)

    suite = suite!(ctx.site, admin)
    case!(suite, "Refunds", question: "How long does a refund take?", expect: [note])
    run!(suite)

    project = create_project!(actor: admin, tenant: ctx.site.id)
    ctx = Map.merge(ctx, %{admin: admin, project: project})
    Map.put(ctx, :workflow, made!(ctx))
  end

  defp rows(ctx) do
    {:ok, view, _html} =
      live(log_in(build_conn_for_host(), ctx.admin), Routes.evals_path())

    # The first look makes the suites while the table reads. The table then reads once for what the page
    # made and once for what it heard of it, each after the one before.
    _first = render_async(view)
    _made = render_async(view)

    view
    |> render_async()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=evals-row]")
    |> Map.new(fn row ->
      {words(row, "[data-role=name]"),
       %{share: words(row, "[data-role=share]"), says: words(row, "*"), tone: tone(row)}}
    end)
  end

  defp words(row, selector) do
    row
    |> LazyHTML.query(selector)
    |> LazyHTML.text()
    |> unmarked()
    |> String.split()
    |> Enum.join(" ")
  end

  defp tone(row), do: row |> LazyHTML.attribute("data-tone") |> List.first()

  test "Knowledge search has its numbers, the workflow its template's examples, then no model, then no row",
       ctx do
    name = ctx.workflow.name
    assert %{"Knowledge search" => search, ^name => workflow} = first = rows(ctx)

    assert Enum.sort(Map.keys(first)) ==
             Enum.sort([
               "Agents and tools",
               "Builder assistant",
               "Checks and judges",
               "Coding agents",
               "Knowledge search",
               "MCP hub",
               "Safety",
               "Workflow steps",
               name
             ])

    # What people mark, and tasks on the site's own repositories: both start with none.
    for own <- ["Checks and judges", "Coding agents"],
        do: assert(first[own].says =~ "Cases none", own)

    assert %{"Safety" => safety, "Agents and tools" => agents, "Workflow steps" => steps} = first
    assert safety.says =~ "Cases 6"
    assert agents.says =~ "Cases 5"
    assert steps.says =~ "Cases 10"
    assert first["MCP hub"].says =~ "Cases 12"
    assert first["Builder assistant"].says =~ "Cases 8"
    assert search.says =~ "1 of 1"
    assert search.tone == "ok"
    assert workflow.says =~ "Cases 5"
    refute workflow.share =~ "%"

    for provider <- Ash.read!(ModelProvider, opts(ctx)) do
      provider
      |> Ash.Changeset.for_update(:update, %{turned_off: true, reason: "A test."}, opts(ctx))
      |> Ash.update!()
    end

    assert %{^name => %{share: "Not checked", says: says, tone: tone}} = rows(ctx)
    assert says =~ "Not checked no model"
    refute tone == "ok"

    :ok = MishkaAutomation.destroy_workflow!(ctx.workflow, opts(ctx))
    refute Map.has_key?(rows(ctx), name)
  end
end
