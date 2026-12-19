# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SettingsCustomChannelsTest do
  @moduledoc """
  The site's own channels in the Chat channels part (#191): "Add a channel" saves one through the
  window's gervaz form, with a bad path refused under its field; the row shows with the Custom
  chip and opens its edit window; one saved elsewhere reaches the open table; Remove asks first
  and is refused while a workflow sends through it; a master on All sites sees each site's
  channels with the site's name, and a site admin never another site's.
  """
  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  @path "/admin/dashboard/automation/settings?section=channels"
  @secret "pager-secret-for-the-page"
  @body ~s({"text": "{{text}}"})

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    MishkaAutomation.create_connection!(
      %{name: "Pager API", kind: "bearer", secret: @secret, base_url: "https://pager.example"},
      opts
    )

    %{admin: admin, site_conn: log_in(build_conn_for_host(), admin), opts: opts}
  end

  # A message the part hears reaches it in a later message, and its toast in one more.
  defp settled(view) do
    render(view)
    render(view)
    render(view)
  end

  defp settle(view) do
    render(view)
    render(view)
    render_async(view)
  end

  defp window_text(html),
    do:
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#channel-window")
      |> LazyHTML.text()
      |> unmarked()

  defp open(conn) do
    {:ok, view, _html} = live(conn, @path)
    render_async(view)
    view
  end

  defp typed(path),
    do: %{
      "form" => %{
        "name" => "Team pager",
        "connection" => "Pager API",
        "method" => "post",
        "path" => path,
        "body" => @body
      }
    }

  defp channel!(opts, name \\ "Team pager"),
    do:
      MishkaAutomation.create_channel!(
        %{name: name, connection: "Pager API", path: "/v2/messages", body: @body},
        opts
      )

  test "a channel is added in its window, a bad path refused under its field", ctx do
    view = open(ctx.site_conn)
    assert has_element?(view, "[data-testid=channel-empty]")

    view |> element("[data-testid=settings-channels-new]") |> render_click()
    html = view |> form("#channel-window form") |> render_submit(typed("http://evil.test/x"))
    assert unmarked(html) =~ "no full address, no // and no .."
    assert MishkaAutomation.list_channels!(ctx.opts) == []

    view |> form("#channel-window form") |> render_submit(typed("/v2/messages"))
    assert unmarked(settled(view)) =~ "&quot;Team pager&quot; was saved."

    assert [%{slug: "team-pager"}] = MishkaAutomation.list_channels!(ctx.opts)
    settle(view)

    assert has_element?(
             view,
             ~s([data-testid=settings-custom-channel][data-key="custom.team-pager"]),
             "POST /v2/messages"
           )

    assert has_element?(view, "[data-testid=settings-custom-chip]", "Custom")
    assert has_element?(view, "[data-testid=settings-menu-channels-count]", words("1"))
    refute render(view) =~ @secret
  end

  test "the window draws the body's example as written, with no message warning in the log",
       ctx do
    # The host's backend reads every gervaz label as MessageFormat 2, as the CMS does.
    Application.put_env(:mishka_gervaz, :gettext_backend, MishkaCmsCore.Gettext)
    on_exit(fn -> Application.delete_env(:mishka_gervaz, :gettext_backend) end)
    view = open(ctx.site_conn)

    log =
      ExUnit.CaptureLog.capture_log([level: :warning], fn ->
        view |> element("[data-testid=settings-channels-new]") |> render_click()
      end)

    assert attribute_words(view, "#channel-window textarea", "placeholder") == [
             ~s({"to": "{{to}}", "text": "{{text}}"})
           ]

    assert log == ""
  end

  test "a bad body and a bad path are both refused under their fields, with no message warning",
       ctx do
    Application.put_env(:mishka_gervaz, :gettext_backend, MishkaCmsCore.Gettext)
    on_exit(fn -> Application.delete_env(:mishka_gervaz, :gettext_backend) end)
    view = open(ctx.site_conn)
    view |> element("[data-testid=settings-channels-new]") |> render_click()

    bad = put_in(typed("http://evil.test/x"), ["form", "body"], "not json at all")

    {html, log} =
      ExUnit.CaptureLog.with_log([level: :warning], fn ->
        view |> form("#channel-window form") |> render_submit(bad)
      end)

    assert window_text(html) =~ "no full address, no // and no .."

    assert window_text(html) =~
             ~s(The body is not JSON: write an object, like {"text": "{{text}}"}.)

    assert log == ""
    assert MishkaAutomation.list_channels!(ctx.opts) == []

    {html, log} =
      ExUnit.CaptureLog.with_log([level: :warning], fn ->
        view
        |> form("#channel-window form")
        |> render_submit(put_in(bad, ["form", "body"], ~s({"text": "{{name}}"})))
      end)

    assert window_text(html) =~ "The body may hold only {{text}}, {{to}} and {{subject}}."
    assert log == ""
  end

  test "a channel saved elsewhere reaches the open table; a row opens its edit window", ctx do
    view = open(ctx.site_conn)
    channel = channel!(ctx.opts)

    assert settle(view) =~ "Team pager"

    view |> element("[data-testid=settings-custom-channel]") |> render_click()
    assert has_element?(view, "#channel-window [data-testid=channel-remove]")
    assert render(view) =~ "Change the channel"

    params = put_in(typed("/v2/notes")["form"]["name"], "Night pager")
    view |> form("#channel-window form") |> render_submit(params)
    settled(view)

    assert %{name: name, path: "/v2/notes", slug: "team-pager"} =
             Ash.get!(MishkaAutomation.Channel, channel.id, ctx.opts)

    assert to_string(name) == "Night pager"
  end

  test "Remove asks first and is refused while a workflow sends through it", ctx do
    channel!(ctx.opts)
    project = create_project!(%{name: "Ops"}, ctx.opts)

    draft = %{
      "meta" => %{"name" => "Page the on-call"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "page",
          "group" => "main",
          "type" => "cms.send_message",
          "name" => "Page them",
          "settings" => %{"channel" => "custom.team-pager", "text" => "Hi"}
        }
      ]
    }

    published_workflow!(%{project_id: project.id, draft: draft}, ctx.opts)

    view = open(ctx.site_conn)
    view |> element("[data-testid=settings-custom-channel]") |> render_click()
    view |> element("[data-testid=channel-remove]") |> render_click()

    assert unmarked(settled(view)) =~ "Remove &quot;Team pager&quot;?"
    render_submit(view, "question_confirm", %{})

    assert unmarked(settled(view)) =~ "Page the on-call"
    assert [_kept] = MishkaAutomation.list_channels!(ctx.opts)
  end

  describe "sites" do
    setup do
      shop = create_site!(name: "shop", host: "shop.localhost", active: true)
      cache_site(shop)
      keeper = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: shop.id)
      shop_opts = [actor: keeper, tenant: shop.id]

      MishkaAutomation.create_connection!(
        %{name: "Pager API", kind: "bearer", secret: @secret, base_url: "https://pager.example"},
        shop_opts
      )

      %{shop: shop, shop_opts: shop_opts}
    end

    test "a master on All sites sees each site's channels with the site's name", ctx do
      channel!(ctx.opts, "Home pager")
      channel!(ctx.shop_opts, "Shop pager")

      view = open(ctx.conn)

      assert has_element?(view, "[data-testid=settings-custom-channel]", "Home pager")
      assert has_element?(view, "[data-testid=settings-custom-channel]", "Shop pager")
      assert has_element?(view, "[data-testid=settings-custom-channel-site]", "shop")
    end

    test "a site admin sees only their own site's channels", ctx do
      channel!(ctx.shop_opts, "Shop pager")

      view = open(ctx.site_conn)
      refute render(view) =~ "Shop pager"
      assert has_element?(view, "[data-testid=channel-empty]")
    end
  end
end
