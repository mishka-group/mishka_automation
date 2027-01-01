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

  import MishkaAutomation.Test.Leaving, only: [asks?: 1, assert_close_asks: 2]
  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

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

  test "the connection it sends with is called a chat channel in the list", ctx do
    channel!(ctx.opts)

    assert %{for_channel: true} =
             MishkaAutomation.Connection
             |> Ash.Query.filter(name == "Pager API")
             |> Ash.Query.load(:for_channel)
             |> Ash.read_one!(ctx.opts)
  end

  test "a channel is added in its window, a bad path refused under its field", ctx do
    view = open(ctx.site_conn)
    assert has_element?(view, "[data-testid=channel-empty]")

    view |> element("[data-testid=settings-channels-new]") |> render_click()

    html =
      view
      |> form("#channel-window form:not([id*=test])")
      |> render_submit(typed("http://evil.test/x"))

    assert unmarked(html) =~ "no full address, no // and no .."
    assert MishkaAutomation.list_channels!(ctx.opts) == []

    view |> form("#channel-window form:not([id*=test])") |> render_submit(typed("/v2/messages"))
    assert unmarked(render(settled(view))) =~ "&quot;Team pager&quot; was saved."

    assert [%{slug: "team-pager"}] = MishkaAutomation.list_channels!(ctx.opts)
    settled(view)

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
        view |> form("#channel-window form:not([id*=test])") |> render_submit(bad)
      end)

    assert window_text(html) =~ "no full address, no // and no .."

    assert window_text(html) =~
             ~s(The body is not JSON: write an object, like {"text": "{{text}}"}.)

    assert log == ""
    assert MishkaAutomation.list_channels!(ctx.opts) == []

    {html, log} =
      ExUnit.CaptureLog.with_log([level: :warning], fn ->
        view
        |> form("#channel-window form:not([id*=test])")
        |> render_submit(put_in(bad, ["form", "body"], ~s({"text": "{{name}}"})))
      end)

    assert window_text(html) =~ "The body may hold only {{text}}, {{to}} and {{subject}}."
    assert log == ""
  end

  test "a channel saved elsewhere reaches the open table; a row opens its edit window", ctx do
    view = open(ctx.site_conn)
    channel = channel!(ctx.opts)

    assert render(settled(view)) =~ "Team pager"

    view |> element("[data-testid=settings-custom-channel]") |> render_click()
    assert has_element?(view, "#channel-window [data-testid=channel-remove]")
    assert render(view) =~ "Change the channel"

    params = put_in(typed("/v2/notes")["form"]["name"], "Night pager")
    view |> form("#channel-window form:not([id*=test])") |> render_submit(params)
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

    assert unmarked(render(settled(view))) =~ "Remove &quot;Team pager&quot;?"
    render_submit(view, "question_confirm", %{})

    assert unmarked(render(settled(view))) =~ "Page the on-call"
    assert [_kept] = MishkaAutomation.list_channels!(ctx.opts)
  end

  describe "the window of a saved channel" do
    setup :set_req_test_to_shared

    setup ctx do
      MishkaAutomation.create_connection!(
        %{name: "Open pager", kind: "bearer", secret: @secret, base_url: "https://93.184.215.14"},
        ctx.opts
      )

      channel =
        MishkaAutomation.create_channel!(
          %{name: "Team pager", connection: "Open pager", path: "/v2/messages", body: @body},
          ctx.opts
        )

      %{channel: channel}
    end

    defp edit(conn) do
      view = open(conn)
      view |> element("[data-testid=settings-custom-channel]") |> render_click()
      view
    end

    defp send_test(view, text) do
      view
      |> element("[data-testid=channel-trial] form")
      |> render_submit(%{"form" => %{"to" => "ops", "text" => text}})

      view |> settled() |> render()
    end

    test "Test it really sends one message and says how it went", ctx do
      test = self()

      stub_net(fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:sent, conn.request_path, body})
        Req.Test.json(conn, %{})
      end)

      for conn <- [ctx.site_conn, ctx.conn] do
        view = edit(conn)
        html = send_test(view, "Hello there")

        assert_received {:sent, "/v2/messages", body}
        assert JSON.decode!(body) == %{"text" => "Hello there"}
        assert has_element?(view, "[data-testid=channel-test-result][data-outcome=answered]")

        assert has_element?(
                 view,
                 "[data-testid=channel-test-calls][href*='/settings/connections/open-pager']"
               )

        refute html =~ @secret
      end

      calls = Ash.read!(MishkaAutomation.ConnectionCall, ctx.opts)
      assert [%{source: :test}, %{source: :test}] = calls
    end

    test "a test message typed is asked about, and nothing is asked once it was sent", ctx do
      stub_net(&Req.Test.json(&1, %{}))
      view = edit(ctx.site_conn)
      typed = %{"form" => %{"to" => "ops", "text" => "Half a sen"}}
      view |> element("[data-testid=channel-trial] form") |> render_change(typed)
      assert_close_asks(view, "channel-window")

      send_test(view, "Hello there")
      render_click(view, "close_window", %{"id" => "channel-window"})
      refute asks?(view)
    end

    test "a service that is not there, and an empty text, are said in the window", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 404, ""))
      view = edit(ctx.site_conn)

      send_test(view, "")
      refute has_element?(view, "[data-testid=channel-test-result]")

      send_test(view, "Hello")
      assert has_element?(view, "[data-outcome=failed]", words("The server answered 404."))
    end

    test "New workflow from this channel makes a draft its service starts, listed with its address once published",
         ctx do
      create_project!(%{name: "Ops"}, ctx.opts)
      view = edit(ctx.site_conn)
      assert has_element?(view, "[data-testid=channel-hears-none]")

      view |> element("[data-testid=channel-new-workflow]") |> render_click()
      [workflow] = MishkaAutomation.list_workflows!(ctx.opts)
      {path, _flash} = assert_redirect(view)
      assert path == MishkaAutomationWeb.Routes.builder_path(workflow.id)
      assert unmarked(workflow.name) == "Messages from Team pager"

      assert [%{"type" => "webhook", "settings" => %{"channel" => "custom.team-pager"}}] =
               workflow.draft["triggers"]

      view = edit(ctx.site_conn)
      assert has_element?(view, "[data-testid=channel-heard-quiet]", "publish it")
      refute has_element?(view, "[data-testid=channel-heard-address]")

      draft =
        Map.merge(workflow.draft, %{
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => [
            %{
              "id" => "note",
              "group" => "main",
              "type" => "flow.log",
              "name" => "Note it",
              "settings" => %{"message" => "heard"}
            }
          ]
        })

      workflow
      |> MishkaAutomation.save_draft!(draft, ctx.opts)
      |> MishkaAutomation.publish_workflow!(ctx.opts)

      [trigger] = Ash.read!(MishkaAutomation.Trigger, ctx.opts)

      for conn <- [ctx.site_conn, ctx.conn] do
        view = edit(conn)

        assert has_element?(
                 view,
                 "[data-testid=channel-heard-address]",
                 "/webhooks/automation/#{trigger.id}/#{trigger.secret_hint}"
               )
      end
    end

    test "a person who may not make a workflow sees the button pale, with why", ctx do
      narrow = narrow_conn(ctx.site, ["admin:dashboard:automation:settings"])
      view = edit(narrow)

      assert has_element?(
               view,
               "[data-testid=channel-new-workflow][disabled][title*='no project you may']"
             )
    end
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
