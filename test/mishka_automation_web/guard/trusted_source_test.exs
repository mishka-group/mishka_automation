# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Guard.TrustedSourceTest do
  @moduledoc """
  A person says on the page of a connection, or beside a webhook in Triggers, that the site trusts it
  (`MishkaAutomation.Guard.Trusted`), after a question, and takes it back; the Audit names a workflow such a source starts.
  """
  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Trigger
  alias MishkaAutomationWeb.Builder.{Audit, Document}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.Graph

  @signed %{"type" => "webhook", "settings" => %{"verify" => "hmac_sha256"}}

  setup :serve_localhost!

  defp flow(ctx, trigger) do
    ctx = trigger |> live_workflow(site: ctx.site) |> Map.put(:site, ctx.site)
    ctx |> Map.put(:conn, log_in(build_conn_for_host(), ctx.admin)) |> Map.put(:opts, opts(ctx))
  end

  defp tab(ctx) do
    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}?tab=triggers")

    view
  end

  defp webhook(ctx),
    do: Enum.find(Ash.read!(Trigger, ctx.opts), &(&1.workflow_id == ctx.workflow.id))

  defp started(ctx) do
    {:ok, graph} = ctx.workflow.draft |> Document.to_graph() |> Graph.builder()

    graph
    |> Graph.dump()
    |> Audit.findings(%{id: ctx.workflow.id, actor: ctx.admin, site_id: ctx.site.id})
    |> Enum.filter(&(&1[:rule] == "trusted_start"))
  end

  test "a webhook that checks a signature is trusted after a question, and named by the Audit",
       ctx do
    ctx = flow(ctx, @signed)
    view = tab(ctx)
    assert started(ctx) == []
    assert has_element?(view, "[data-testid=trigger-words]", "asks a person first")

    view |> element("[data-testid=trigger-trust]") |> render_click()
    view |> element("[data-testid=trigger-trust-cancel]") |> render_click()
    refute webhook(ctx).trusted_at

    view |> element("[data-testid=trigger-trust]") |> render_click()
    view |> element("[data-testid=trigger-trust-confirm]") |> render_click()
    assert webhook(ctx).trusted_by_id == ctx.admin.id
    assert has_element?(view, "[data-testid=trigger-trusted]")

    assert has_element?(
             view,
             "[data-testid=trigger-words]",
             words("counts as this site's own words")
           )

    assert [%{level: :note}] = started(ctx)

    view |> element("[data-testid=trigger-untrust]") |> render_click()
    refute webhook(ctx).trusted_at
    refute has_element?(view, "[data-testid=trigger-trusted]")
  end

  test "one that checks nothing offers no trust", ctx do
    ctx = flow(ctx, %{"type" => "webhook", "settings" => %{"verify" => "none"}})
    view = tab(ctx)
    refute has_element?(view, "[data-testid=trigger-trust]")
    assert has_element?(view, "[data-testid=trigger-words]", "checks a signature")
  end

  test "a connection is trusted on its page after a question", ctx do
    ctx = flow(ctx, @signed)

    connection =
      MishkaAutomation.create_connection!(
        %{
          name: "Warehouse",
          kind: "api_key",
          base_url: "https://93.184.215.14",
          secret: "a-test-value"
        },
        ctx.opts
      )

    {:ok, view, _html} = live(ctx.conn, Routes.connection_path(connection, tab: "settings"))
    refute has_element?(view, "[data-testid=connection-trusted]")

    view |> element("[data-testid=connection-trust-turn]") |> render_click()
    refute MishkaAutomation.get_connection!(connection.id, ctx.opts).trusted_at

    render_submit(view, "question_confirm", %{})
    assert MishkaAutomation.get_connection!(connection.id, ctx.opts).trusted_at
    assert has_element?(view, "[data-testid=connection-trusted]")

    view |> element("[data-testid=connection-trust-turn]") |> render_click()
    refute MishkaAutomation.get_connection!(connection.id, ctx.opts).trusted_at
  end
end
