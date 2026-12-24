# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.KnownFindingsTest do
  @moduledoc """
  Forty posts were written before "Every image has alt text" was a rule (#337). A workflow that looks
  at the posts goes on beside them and lists them as known; "A URL to a draft blog post, with approval"
  writes a draft with a bare image, is asked twice to write it anew, and then waits, because that one
  is new. The editor marks it as known with a reason, and the run goes on to the approval card.
  """
  # The blog, the stand-in's provider and the net's stub are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.UrlToDraft
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.{Finding, Scope}
  alias MishkaAutomation.Test.{BlogDesk, UrlToDraft}

  @bare ~s(<p>The blue mug is back.</p><img src="/mug.webp">)

  setup :automation_site
  setup :set_req_test_to_shared

  setup %{site: site} do
    BlogDesk.install!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    %{admin: admin, project: create_project!(actor: admin, tenant: site.id)}
    |> Map.merge(models!(site, admin))
  end

  # A post of last month, as its id says.
  defp old!(ctx, title) do
    ms = DateTime.utc_now() |> DateTime.add(-30, :day) |> DateTime.to_unix(:millisecond)
    <<_now::48, rest::80>> = Ecto.UUID.dump!(Ash.UUIDv7.generate())
    id = Ecto.UUID.load!(<<ms::48, rest::80>>)
    BlogDesk.post!(ctx.site.id, %{id: id, title: title, content: @bare})
  end

  defp looks!(ctx) do
    draft = %{
      "meta" => %{"name" => "Look at the posts"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "read", "name" => "Read"}],
      "steps" => [
        %{
          "id" => "read",
          "group" => "read",
          "type" => "cms.tool_call",
          "name" => "Read the posts",
          "settings" => %{"tool" => "blog:blog_post:read", "args" => %{}, "limit" => 50},
          "checks" => [Packs.ref("content", "light")]
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(opts(ctx)) |> at_level!(4)
  end

  defp checked(%{"id" => "write"} = step),
    do: Map.put(step, "checks", [Packs.ref("content", "light")])

  defp checked(step), do: step

  defp writes_drafts!(ctx) do
    workflow =
      MishkaAutomation.create_from_template!(
        "url_to_draft",
        %{answers: %{"approver" => "user:" <> ctx.admin.id}},
        opts(ctx)
      )

    draft =
      update_in(workflow.draft, ["steps"], fn steps ->
        Enum.map(steps, &checked/1)
      end)

    saved = MishkaAutomation.save_draft!(workflow, draft, opts(ctx))
    {:ok, published} = MishkaAutomation.publish_workflow(saved, %{}, opts(ctx))
    at_level!(published, 2)
  end

  defp findings(ctx, seen),
    do: Finding |> Ash.Query.filter(seen == ^seen and state == :open) |> Ash.read!(opts(ctx))

  test "forty known posts stop nothing; the one new image keeps its draft from going on", ctx do
    for n <- 1..40, do: old!(ctx, "Old post #{n}")
    run = start_run!(%{workflow_id: looks!(ctx).id}, opts(ctx))
    drain()
    assert reload(ctx, run).state == :succeeded
    assert ctx |> findings(:known) |> MapSet.new(& &1.about) |> MapSet.size() == 40
    assert findings(ctx, :new) == []

    page!()
    facts!(ctx)
    for _round <- 1..3, do: writes!(ctx, @bare)
    run = run!(ctx, writes_drafts!(ctx), UrlToDraft.url())

    assert %{purpose: :review, decision: %{"review" => "checks"}} = card!(ctx, run)
    assert [%{check_name: "Every image has alt text", lasting: false} = new] = findings(ctx, :new)
    assert Enum.count(BlogDesk.posts(ctx.site.id)) == 40

    {:ok, _known} = Scope.update(new, :know, %{why: "The photo comes on Monday."}, ctx.admin)
    drain()
    assert %{purpose: :step} = card!(ctx, run)
    assert findings(ctx, :new) == []
  end
end
