# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.UrlToDraftWebhookTest do
  @moduledoc """
  A webhook start added to a workflow made from "A URL to a draft blog post, with approval"
  (#269): a call with the page's address under `url` starts the run a person's start would. The address came from
  outside, so a person says yes to it before the page is opened; the approved draft then becomes a post made as the
  workflow's owner. A call with no `url` starts nothing.
  """
  # The blog, the stand-in's provider, the net's stub and the site localhost serves are the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.UrlToDraft
  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest, except: [open_browser: 1]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Test.BlogDesk

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{site: site} do
    BlogDesk.install!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    ctx =
      %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}
      |> Map.merge(models!(site, admin))

    workflow = made!(ctx)

    trigger =
      MishkaAutomation.add_trigger!(
        %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "address"}},
        opts(ctx)
      )

    path = "/webhooks/automation/#{trigger.id}/#{trigger.__metadata__.secret}"
    Map.merge(ctx, %{workflow: workflow, path: path})
  end

  defp call(ctx, body) do
    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> post(ctx.path, JSON.encode!(body))
  end

  test "a call with the page's address asks before it opens the page, then makes a draft post after the approval",
       ctx do
    page!()
    facts!(ctx)
    writes!(ctx)

    assert %{"result" => "started"} = json_response(call(ctx, %{"url" => url()}), 202)
    drain()

    assert [run] = MishkaAutomation.list_runs!(opts(ctx))
    run = reload(ctx, run)
    assert {run.state, run.started_by_kind} == {:waiting, :webhook}

    refute_received {:ai_stand_in, _port, _seen}
    card = card!(ctx, run)

    {:ok, view, _html} =
      build_conn_for_host()
      |> log_in(ctx.admin)
      |> live("/admin/dashboard/automation/decisions?tab=waiting&card=" <> card.id)

    render_async(view)
    assert has_element?(view, "#chosen-#{card.id}", url())
    assert has_element?(view, "[data-testid=chosen-why]", "decide where this call goes")
    assert has_element?(view, "[data-testid=chosen-words]", words("A webhook"))

    run = opens!(ctx, run)
    assert {run.state, card!(ctx, run).purpose} == {:waiting, :step}

    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded

    assert [post] = BlogDesk.posts(ctx.site.id)
    assert post.slug == "blue-mugs-are-back-#{run.number}"
    assert post.made_by_id == ctx.workflow.owner_id
  end

  test "a signed webhook the site trusts opens the page without asking, and still waits for the approval",
       ctx do
    page!()
    facts!(ctx)
    writes!(ctx)
    %{trigger: trigger, secret: secret} = trusted_webhook!(ctx, ctx.workflow)
    body = JSON.encode!(%{"url" => url()})
    path = "/webhooks/automation/#{trigger.id}/#{trigger.secret_hint}"

    called = build_conn_for_host() |> signed(secret, body) |> post(path, body)
    assert %{"result" => "started"} = json_response(called, 202)
    drain()

    assert [run] = MishkaAutomation.list_runs!(opts(ctx))
    assert card!(ctx, run).purpose == :step
    assert answer!(ctx, run, %{"answer" => "approved"}).state == :succeeded
    assert [_post] = BlogDesk.posts(ctx.site.id)
  end

  test "a call with no address starts nothing and says what is missing", ctx do
    assert %{"note" => note} = json_response(call(ctx, %{"link" => url()}), 200)
    assert unmarked(note) =~ "The address of the page"
    assert MishkaAutomation.list_runs!(opts(ctx)) == []
    refute_received {:ai_stand_in, _port, _seen}
  end
end
