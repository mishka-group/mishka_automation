# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksWriterLineTest do
  @moduledoc """
  The line of the lesson writer on Checks and learning (#423): its model, its month and its limit, for one site and for
  a master on All sites, a line a site.
  """
  # The stand-in's provider is the node's, and so are the site's settings.
  use MishkaAutomation.ConnCase, async: false

  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Checks.WriterLine
  alias MishkaAutomationWeb.Routes

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{site: site, admin: admin}
  end

  defp drawn(actor, site_id) do
    {:ok, view, _html} =
      live_isolated(build_conn(), MishkaAutomationWeb.ChecksWriterLineTest.Page,
        session: %{"actor" => actor, "site_id" => site_id}
      )

    render_async(view)
    view
  end

  defmodule Page do
    @moduledoc "Holds the line as Checks and learning does."
    use Phoenix.LiveView

    @impl true
    def mount(_params, %{"actor" => actor, "site_id" => site_id}, socket),
      do: {:ok, assign(socket, context: %{actor: actor, site_id: site_id})}

    @impl true
    def render(assigns) do
      ~H"""
      <.live_component module={WriterLine} id="checks-writer" context={@context} />
      """
    end
  end

  test "says that no model writes, then which one, and that it is switched off", ctx do
    line = "[data-testid=checks-writer-line]"
    view = drawn(ctx.admin, ctx.site.id)
    assert has_element?(view, line <> "[data-state=none]")
    assert has_element?(view, ~s(a[href="#{Routes.settings_path("models")}"]))

    AI.provider!(AI.stand_in!(),
      actor: ctx.admin,
      tenant: ctx.site.id,
      fallback: false,
      models: ["stand-in-small"]
    )

    view = drawn(ctx.admin, ctx.site.id)
    assert view |> element(line <> "[data-state=writes]") |> render() |> unmarked() =~ "$2"
    assert has_element?(view, line, "stand-in-small")

    {:ok, _put} =
      MishkaCmsCore.Settings.put("automation.learning.month_cap", 0, site_id: ctx.site.id)

    assert ctx.admin |> drawn(ctx.site.id) |> has_element?(line <> "[data-state=held]")
  end

  test "a master on All sites reads a line a site, and more of them on a press" do
    for _site <- 1..6, do: create_site!()
    master = create_user_with_permissions!(["admin:dashboard:*"])
    view = drawn(master, nil)

    lines = fn ->
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=checks-writer-line]")
      |> Enum.count()
    end

    assert lines.() == 5
    view |> element("[data-testid=checks-writer-more]") |> render_click()
    render_async(view)
    assert lines.() > 5
  end

  test "who may not open the settings reads it without the way", ctx do
    reader =
      create_user_with_permissions!(["admin:dashboard:automation:knowledge"],
        site_id: ctx.site.id
      )

    view = drawn(reader, ctx.site.id)
    assert has_element?(view, "[data-testid=checks-writer-line]")
    refute has_element?(view, "[data-testid=checks-writer-set]")
  end
end
