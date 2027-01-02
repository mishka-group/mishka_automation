# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SettingsRecordPagesTest do
  @moduledoc """
  The pages the Settings page opens: one connection (its settings changed in place, paused with an
  Undo, removed after asking, another site's connection not here, a master on All sites reaching
  any site's), one provider and one plugin (each switched off after asking, an unknown one not
  here).
  """
  # serve_localhost!/1 caches the master site for the whole node; the settings cache is every
  # test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Settings.{Channels, Installed}
  alias MishkaAutomation.Test.Hooks.Channels, as: TestChannels
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCore.Localized

  @secret "wh-7d1e-secret-for-the-page"

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    connection =
      MishkaAutomation.create_connection!(
        %{name: "Help desk", kind: "webhook_secret", secret: @secret},
        opts
      )

    %{
      admin: admin,
      site_conn: log_in(build_conn_for_host(), admin),
      opts: opts,
      connection: connection
    }
  end

  defp path(connection, opts \\ []),
    do: MishkaAutomationWeb.Routes.connection_path(connection, opts)

  describe "one connection" do
    test "draws its name, its health and never its secret", ctx do
      {:ok, view, html} = live(ctx.site_conn, path(ctx.connection))

      assert has_element?(view, "[data-testid=connection-page] h1", "Help desk")
      assert has_element?(view, "[data-testid=connection-stats]")
      refute html =~ @secret
    end

    test "a workflow that starts using it joins Used by without a reload", ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, tab: "used"))
      render_async(view)
      refute render(view) =~ "Calls the desk"

      project = create_project!(%{name: "Desk"}, ctx.opts)

      create_workflow!(
        %{
          project_id: project.id,
          draft: %{
            "meta" => %{"name" => "Calls the desk"},
            "triggers" => [%{"type" => "manual"}],
            "groups" => [%{"key" => "g", "name" => "g"}],
            "steps" => [
              %{
                "id" => "call",
                "group" => "g",
                "type" => "http",
                "name" => "Call",
                "settings" => %{"url" => "/ping", "connection" => "Help desk"}
              }
            ]
          }
        },
        ctx.opts
      )

      settled(view)
      assert render(view) =~ "Calls the desk"
    end

    test "its settings are changed in place and the secret is kept", ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, tab: "settings"))

      view
      |> form("[data-testid=connection-settings] form")
      |> render_submit(%{"form" => %{"description" => "Answers tickets", "secret" => ""}})

      assert render(settled(view)) =~ "are saved."
      kept = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      assert kept.description == "Answers tickets"
      assert kept.sealed_secret == ctx.connection.sealed_secret
    end

    defp settings(conn, connection) do
      {:ok, view, _html} = live(conn, path(connection, tab: "settings"))
      view
    end

    defp settings_form(view, values),
      do: form(view, "[data-testid=connection-settings] form", %{"form" => values})

    defp saved_by(view),
      do: view |> element("[data-testid=connection-saved-by]") |> render() |> unmarked()

    defp named?(view, name),
      do:
        has_element?(
          view,
          "[data-testid=connection-settings] [name='form[name]'][value='#{name}']"
        )

    test "a save elsewhere is followed by an untouched form and told over unsaved words", ctx do
      other =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      hers = settings(log_in(build_conn_for_host(), other), ctx.connection)
      [typing, idle] = for _tab <- 1..2, do: settings(ctx.site_conn, ctx.connection)

      typing |> settings_form(%{"description" => "Mine"}) |> render_change()
      hers |> settings_form(%{"name" => "Front desk"}) |> render_submit()
      for view <- [typing, idle, hers], do: settled(view)

      said = saved_by(typing)

      assert said =~
               MishkaAutomation.People.display(other) <> " saved this while you had it open."

      assert said =~ "What you typed is kept"
      assert named?(typing, "Help desk")

      for view <- [idle, hers] do
        assert named?(view, "Front desk")
        refute has_element?(view, "[data-testid=connection-saved-by]")
      end

      typing |> settings_form(%{"description" => "Mine"}) |> render_submit()

      assert unmarked(render(settled(typing))) =~
               ~s(The settings of &quot;Front desk&quot; are saved.)

      refute has_element?(typing, "[data-testid=connection-saved-by]")
      assert named?(typing, "Front desk")

      # Undoing what was typed leaves nothing to be told, and the form follows.
      idle |> settings_form(%{"description" => "Another"}) |> render_change()
      hers |> settings_form(%{"name" => "Desk"}) |> render_submit()
      settled(hers)
      settled(idle)
      assert saved_by(idle) =~ "saved this while you had it open."
      idle |> settings_form(%{"description" => "Mine"}) |> render_change()
      settled(idle)
      refute has_element?(idle, "[data-testid=connection-saved-by]")
      assert named?(idle, "Desk")
    end

    test "what two people both changed is said by its value, a secret never", ctx do
      [first, second] = for _tab <- 1..2, do: settings(ctx.site_conn, ctx.connection)
      second |> settings_form(%{"name" => "Back desk"}) |> render_change()

      first
      |> settings_form(%{
        "name" => "Front desk",
        "unattended" => "false",
        "secret" => "wh-first-new-secret"
      })
      |> render_submit()

      settled(first)
      settled(second)
      assert saved_by(second) =~ "You saved this in another tab"

      mine = %{"name" => "Back desk", "secret" => "wh-second-new-secret"}
      html = second |> settings_form(mine) |> render_submit() |> unmarked()

      assert html =~ "Somebody changed this to “Front desk” meanwhile. Save again to keep yours."
      assert html =~ "Somebody saved another key meanwhile. Save again to keep yours."
      refute html =~ "wh-first-new-secret"
      kept = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      assert to_string(kept.name) == "Front desk"

      second |> settings_form(mine) |> render_submit()
      saved = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      assert {to_string(saved.name), saved.unattended} == {"Back desk", false}
      refute saved.sealed_secret == kept.sealed_secret
    end

    test "a key two people both gave, and nothing else, is asked about before the second is kept",
         ctx do
      [first, second] = for _tab <- 1..2, do: settings(ctx.site_conn, ctx.connection)
      second |> settings_form(%{"secret" => "wh-second-new-secret"}) |> render_change()
      first |> settings_form(%{"secret" => "wh-first-new-secret"}) |> render_submit()
      settled(first)
      settled(second)
      kept = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      refute kept.sealed_secret == ctx.connection.sealed_secret

      mine = %{"secret" => "wh-second-new-secret"}
      html = second |> settings_form(mine) |> render_submit() |> unmarked()
      assert html =~ "Somebody saved another key meanwhile. Save again to keep yours."
      refute html =~ "wh-first-new-secret"
      asked = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      assert asked.sealed_secret == kept.sealed_secret

      second |> settings_form(mine) |> render_submit()
      saved = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      refute saved.sealed_secret == kept.sealed_secret
    end

    test "Replace the secret needs a secret and why, seals only it and keeps why in What changed",
         ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))
      view |> element("[data-testid=connection-secret]") |> render_click()

      html =
        view
        |> form("#connection-secret-form-1-form")
        |> render_submit(%{"form" => %{"secret" => "", "reason" => ""}})

      refute unmarked(html) =~ "are saved."
      refute unmarked(render(settled(view))) =~ "is sealed."
      kept = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      assert kept.sealed_secret == ctx.connection.sealed_secret

      view
      |> form("#connection-secret-form-1-form")
      |> render_submit(%{"form" => %{"secret" => "wh-new-secret-for-the-page", "reason" => ""}})

      refute unmarked(render(settled(view))) =~ "is sealed."
      kept = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      assert kept.sealed_secret == ctx.connection.sealed_secret

      view
      |> form("#connection-secret-form-1-form")
      |> render_submit(%{
        "form" => %{
          "secret" => "wh-new-secret-for-the-page",
          "reason" => "Rotated after the audit"
        }
      })

      html = view |> settled() |> render()
      assert unmarked(html) =~ "The new secret of &quot;Help desk&quot; is sealed."
      refute unmarked(html) =~ "wh-new-secret-for-the-page"
      sealed = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      refute sealed.sealed_secret == ctx.connection.sealed_secret
      assert {sealed.name, sealed.kind} == {ctx.connection.name, ctx.connection.kind}

      assert has_element?(
               view,
               "[data-testid=connection-change][data-kind=secret_replaced]",
               words("Rotated after the audit")
             )
    end

    test "Replace the secret of an ended secret says why on its own", ctx do
      ended =
        Ash.Seed.update!(ctx.connection, %{ends_at: DateTime.add(DateTime.utc_now(), -1, :day)})

      {:ok, view, _html} = live(ctx.site_conn, path(ended))
      view |> element("[data-testid=connection-secret]") |> render_click()

      assert has_element?(
               view,
               "#connection-secret-form-1-form textarea",
               "The old secret ended."
             )
    end

    test "Replace the secret says when the new one ends, so an ended connection works again",
         ctx do
      ended =
        Ash.Seed.update!(ctx.connection, %{ends_at: DateTime.add(DateTime.utc_now(), -1, :day)})

      {:ok, view, _html} = live(ctx.site_conn, path(ended))
      view |> element("[data-testid=connection-secret]") |> render_click()
      ends = "#connection-secret-form-1-form select[name='form[ends_in]']"

      assert has_element?(view, ends <> " option[value='never'][selected]")
      refute has_element?(view, ends <> " option[value='keep']")

      view
      |> form("#connection-secret-form-1-form")
      |> render_submit(%{
        "form" => %{
          "secret" => "wh-new-secret-for-the-page",
          "ends_in" => "90",
          "check" => "false"
        }
      })

      assert unmarked(render(settled(view))) =~ "is sealed."

      sealed = MishkaAutomation.get_connection!(ended.id, [load: [:health]] ++ ctx.opts)
      assert sealed.health == :untested
      assert DateTime.diff(sealed.ends_at, DateTime.utc_now(), :day) in 89..90
    end

    test "Replace the secret keeps an end that is still far away, unless another is picked",
         ctx do
      ends_at = DateTime.add(DateTime.utc_now(), 60, :day)
      far = Ash.Seed.update!(ctx.connection, %{ends_at: ends_at})
      {:ok, view, _html} = live(ctx.site_conn, path(far))
      view |> element("[data-testid=connection-secret]") |> render_click()

      view
      |> form("#connection-secret-form-1-form")
      |> render_submit(%{
        "form" => %{
          "secret" => "wh-new-secret-for-the-page",
          "reason" => "Rotated",
          "check" => "false"
        }
      })

      assert unmarked(render(settled(view))) =~ "is sealed."
      assert MishkaAutomation.get_connection!(far.id, ctx.opts).ends_at == far.ends_at
    end

    test "a new connection says it was saved just now, until it is used or no longer new", ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))
      assert has_element?(view, "[data-testid=connection-band]", "Saved just now")

      old = %{inserted_at: DateTime.add(DateTime.utc_now(), -1, :hour)}
      Ash.Seed.update!(ctx.connection, old)
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))
      refute has_element?(view, "[data-testid=connection-band]")
    end

    test "Test it is a use: Saved just now goes, after a reload too, and Last used says so",
         ctx do
      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      shop =
        MishkaAutomation.create_connection!(
          %{name: "Shop desk", kind: "webhook_secret", secret: @secret},
          ctx.opts
        )

      for {conn, connection} <- [
            {ctx.site_conn, ctx.connection},
            {log_in(build_conn_for_host(), master), shop}
          ] do
        {:ok, view, _html} = live(conn, path(connection))
        assert has_element?(view, "[data-testid=connection-band]", "Saved just now")
        assert has_element?(view, "[data-testid=connection-stats]", "never yet")

        view |> element("[data-testid=connection-test]") |> render_click()
        settled(view)

        {:ok, again, _html} = live(conn, path(connection))

        for page <- [view, again] do
          refute has_element?(page, "[data-testid=connection-band]", "Saved just now")
          refute has_element?(page, "[data-testid=connection-stats]", "never yet")
        end
      end
    end

    test "a connection tested as it was saved is still new", ctx do
      saved =
        MishkaAutomation.create_connection!(
          %{name: "Checked", kind: "webhook_secret", secret: @secret, test_after_save: true},
          ctx.opts
        )

      assert saved.last_used_at
      {:ok, view, _html} = live(ctx.site_conn, path(saved))
      assert has_element?(view, "[data-testid=connection-band]", "Saved just now")
    end

    test "one workflow that uses it is said in the singular", ctx do
      project = create_project!(%{name: "Desk"}, ctx.opts)

      step = %{
        "id" => "call",
        "group" => "g",
        "type" => "http",
        "name" => "Call",
        "settings" => %{"url" => "/ping", "connection" => "Help desk"}
      }

      draft = %{
        "meta" => %{"name" => "Calls the desk"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [step]
      }

      create_workflow!(%{project_id: project.id, draft: draft}, ctx.opts)
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))
      render_async(view)

      view |> element("[data-testid=connection-pause]") |> render_click()
      assert unmarked(render(settled(view))) =~ "1 workflow uses it: it waits at its step"
    end

    test "Pause asks first, and Undo turns it on again", ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))

      view |> element("[data-testid=connection-pause]") |> render_click()
      assert unmarked(render(settled(view))) =~ "Pause &quot;Help desk&quot;?"
      render_submit(view, "question_confirm", %{})

      assert unmarked(render(settled(view))) =~ "Please say why, in a few words."
      refute MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts).paused_at

      render_submit(view, "question_confirm", %{"reason" => "The desk moves to a new tool"})

      assert unmarked(render(settled(view))) =~ "&quot;Help desk&quot; is paused."
      paused = MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts)
      assert paused.paused_at

      assert has_element?(
               view,
               "[data-testid=connection-change][data-kind=paused]",
               words("The desk moves to a new tool")
             )

      assert has_element?(
               view,
               "[data-testid=connection-change][data-kind=paused]",
               words("by you")
             )

      send(view.pid, {:toast_undo, :resume})
      settled(view)
      refute MishkaAutomation.get_connection!(ctx.connection.id, ctx.opts).paused_at
    end

    test "Remove asks first, then the connection is gone and the page goes back to the list",
         ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))

      view |> element("[data-testid=connection-remove]") |> render_click()
      assert unmarked(render(settled(view))) =~ "Remove &quot;Help desk&quot;?"
      render_submit(view, "question_confirm", %{})

      assert unmarked(render(settled(view))) =~ "Please say why, in a few words."
      assert [_kept] = MishkaAutomation.list_connections!(ctx.opts)

      render_submit(view, "question_confirm", %{"reason" => "Moved to the new desk"})

      assert_redirect(view, MishkaAutomationWeb.Routes.settings_path("connections"))
      assert MishkaAutomation.list_connections!(ctx.opts) == []

      assert [%{kind: :removed, reason: "Moved to the new desk"} | _rest] =
               MishkaAutomation.ConnectionChange
               |> Ash.Query.for_read(
                 :of_connection,
                 %{connection_id: ctx.connection.id},
                 ctx.opts
               )
               |> Ash.read!()
    end

    test "Remind me keeps a reminder the band shows; Undo and Cancel it take it back", ctx do
      ends =
        Ash.Seed.update!(ctx.connection, %{ends_at: DateTime.add(DateTime.utc_now(), 5, :day)})

      {:ok, view, _html} = live(ctx.site_conn, path(ends))

      view
      |> element("[data-testid=connection-band] button", "Remind me in 3 days")
      |> render_click()

      assert unmarked(render(settled(view))) =~
               "You hear again in 3 days. The page of the connection keeps the warning."

      set = MishkaAutomation.get_connection!(ends.id, ctx.opts)
      assert set.remind_to_id == ctx.admin.id
      day = Localized.date(set.remind_at, :yMMMd)

      assert has_element?(
               view,
               "[data-testid=connection-reminder]",
               words("Reminder set for #{day}")
             )

      send(view.pid, {:toast_undo, :forget_reminder})
      assert unmarked(render(settled(view))) =~ "The reminder is taken back."
      refute MishkaAutomation.get_connection!(ends.id, ctx.opts).remind_at
      refute has_element?(view, "[data-testid=connection-reminder]")

      view
      |> element("[data-testid=connection-band] button", "Remind me in 3 days")
      |> render_click()

      assert has_element?(view, "[data-testid=connection-reminder]")
      view |> element("[data-testid=connection-band] button", "Cancel it") |> render_click()
      refute MishkaAutomation.get_connection!(ends.id, ctx.opts).remind_at
    end

    test "a secret ending in 2 days is reminded of the day before it ends, as the button says",
         ctx do
      ends_at = DateTime.add(DateTime.utc_now(), 2, :day)
      ends = Ash.Seed.update!(ctx.connection, %{ends_at: ends_at})
      day = ends_at |> DateTime.add(-1, :day) |> Localized.date(:yMMMd)

      {:ok, view, _html} = live(ctx.site_conn, path(ends))
      refute has_element?(view, "[data-testid=connection-band] button", words("in 3 days"))

      view
      |> element("[data-testid=connection-band] button", words("Remind me on #{day}"))
      |> render_click()

      assert unmarked(render(settled(view))) =~
               "You hear again on #{day}. The page of the connection keeps the warning."

      set = MishkaAutomation.get_connection!(ends.id, ctx.opts)
      assert Localized.date(set.remind_at, :yMMMd) == day
    end

    test "the address names it by its slug; an old address by id goes to the slug", ctx do
      slug_path = path(ctx.connection)
      assert slug_path == "/admin/dashboard/automation/settings/connections/help-desk"

      {:ok, view, _html} = live(ctx.site_conn, slug_path)
      assert has_element?(view, "[data-testid=connection-page] h1", "Help desk")

      old = "/admin/dashboard/automation/settings/connections/#{ctx.connection.id}?tab=calls"
      assert {:error, {:live_redirect, %{to: to}}} = live(ctx.site_conn, old)
      assert to == path(ctx.connection, tab: "calls")

      renamed =
        MishkaAutomation.update_connection!(ctx.connection, %{name: "Support desk"}, ctx.opts)

      {:ok, view, _html} = live(ctx.site_conn, path(renamed))
      assert has_element?(view, "[data-testid=connection-page] h1", "Support desk")
      assert path(renamed) == slug_path
    end

    test "another site's connection is not here, by its slug or its id", ctx do
      shop = create_site!(name: "shop", host: "shop.localhost", active: true)
      cache_site(shop)
      keeper = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: shop.id)

      theirs =
        MishkaAutomation.create_connection!(
          %{name: "Shop API", kind: "webhook_secret", secret: @secret},
          actor: keeper,
          tenant: shop.id
        )

      for address <- [path(theirs), path(theirs, site: true), path(%{theirs | slug: theirs.id})] do
        {:ok, view, html} = live(ctx.site_conn, address)
        assert has_element?(view, "[data-testid=connection-page]", "This connection is not here")
        refute html =~ "Shop API"
      end
    end

    test "a master on All sites opens a connection by its slug in the site the link names",
         ctx do
      shop = create_site!(name: "shop", host: "shop.localhost", active: true)
      cache_site(shop)
      keeper = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: shop.id)

      theirs =
        MishkaAutomation.create_connection!(
          %{name: "Help desk", kind: "webhook_secret", secret: @secret, description: "Shop desk"},
          actor: keeper,
          tenant: shop.id
        )

      assert theirs.slug == ctx.connection.slug
      assert path(theirs, site: true) =~ "help-desk?site=#{shop.id}"

      {:ok, view, _html} = live(ctx.conn, path(ctx.connection, site: true))
      assert has_element?(view, "[data-testid=connection-page] h1", "Help desk")
      assert has_element?(view, "[data-testid=connection-site]", ctx.site.name)
      assert has_element?(view, "[data-testid=connection-change][data-kind=added]", "Added")

      {:ok, view, _html} = live(ctx.conn, path(theirs, site: true))
      assert has_element?(view, "[data-testid=connection-site]", "shop")
      assert has_element?(view, "[data-testid=connection-page]", "Shop desk")

      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, site: true))
      refute has_element?(view, "[data-testid=connection-site]")
      refute has_element?(view, "[data-testid=connection-page]", "Shop desk")
    end

    test "Seal it and test seals the new secret, tests it and says how the test went", ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))
      view |> element("[data-testid=connection-secret]") |> render_click()

      assert has_element?(view, "[data-testid=connection-secret-save]", "Seal it and test")

      view
      |> form("#connection-secret-form-1-form")
      |> render_submit(%{
        "form" => %{"secret" => "wh-new-secret-for-the-page", "reason" => "Rotated"}
      })

      settled(view)

      assert has_element?(
               view,
               "[data-testid=connection-replaced][data-outcome=answered]",
               "The new secret is sealed and the test passed."
             )

      assert has_element?(view, "[data-testid=connection-change][data-kind=secret_replaced]")
      assert has_element?(view, "[data-testid=connection-change][data-kind=tested]")
    end

    test "a refused test after Replace keeps the new secret and says the check failed", ctx do
      api =
        MishkaAutomation.create_connection!(
          %{
            name: "Stock API",
            kind: "api_key",
            base_url: "https://93.184.215.14",
            secret: @secret
          },
          ctx.opts
        )

      {:ok, view, _html} = live(ctx.site_conn, path(api))
      view |> element("[data-testid=connection-secret]") |> render_click()

      stub_net(&Plug.Conn.send_resp(&1, 401, "token_expired"))

      view
      |> form("#connection-secret-form-1-form")
      |> render_submit(%{"form" => %{"secret" => "a-new-but-wrong-key", "reason" => "Rotated"}})

      settled(view)

      assert has_element?(
               view,
               "[data-testid=connection-replaced][data-outcome=refused]",
               "The new secret is sealed, but the check failed"
             )

      assert has_element?(view, "[data-testid=connection-replaced]", "401")
      kept = MishkaAutomation.get_connection!(api.id, ctx.opts)
      refute kept.sealed_secret == api.sealed_secret
      assert kept.refused_at
    end

    test "with Test it after saving off, the secret is sealed and nothing is tested", ctx do
      refused = Ash.Seed.update!(ctx.connection, %{refused_at: DateTime.utc_now()})
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))
      assert has_element?(view, "[data-testid=connection-band]", "This connection is refused")
      view |> element("[data-testid=connection-secret]") |> render_click()
      assert has_element?(view, "[data-testid=connection-secret-save] span", ~r/^\s*Seal it\s*$/)

      view
      |> form("#connection-secret-form-1-form")
      |> render_submit(%{
        "form" => %{
          "secret" => "wh-new-secret-for-the-page",
          "reason" => "Rotated",
          "check" => "false"
        }
      })

      assert unmarked(render(settled(view))) =~
               "The new secret of &quot;Help desk&quot; is sealed."

      refute has_element?(view, "[data-testid=connection-replaced]")
      refute has_element?(view, "[data-testid=connection-change][data-kind=tested]")

      # What was refused was the old secret, also for who opens the page anew.
      assert MishkaAutomation.get_connection!(refused.id, [load: :health] ++ ctx.opts).health ==
               :untested

      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))
      refute has_element?(view, "[data-testid=connection-band]", "This connection is refused")
      assert has_element?(view, "[data-testid=connection-page]", "Not tested yet")
    end

    test "the button of a connection that is tested on every save always says so", ctx do
      Ash.Seed.update!(ctx.connection, %{test_after_save: true})
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))
      view |> element("[data-testid=connection-secret]") |> render_click()
      assert has_element?(view, "[data-testid=connection-secret-save]", "Seal it and test")
      refute has_element?(view, "[data-testid=connection-secret-save] .hidden")
    end

    test "its times are said in the site's time zone", ctx do
      site_zone!(ctx, "Asia/Tokyo")

      [added] =
        MishkaAutomation.ConnectionChange
        |> Ash.Query.for_read(:of_connection, %{connection_id: ctx.connection.id}, ctx.opts)
        |> Ash.read!()

      {:ok, local} = DateTime.shift_zone(added.inserted_at, "Asia/Tokyo")
      shown = Localized.datetime(local, :yMMMdHm)
      refute shown == Localized.datetime(added.inserted_at, :yMMMdHm)

      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection))
      assert has_element?(view, "[data-testid=connection-change][data-kind=added]", shown)

      {:ok, view, _html} = live(ctx.conn, path(ctx.connection, site: true))
      assert has_element?(view, "[data-testid=connection-change][data-kind=added]", shown)

      tested = MishkaAutomation.test_connection!(ctx.connection, ctx.opts)
      {:ok, at} = DateTime.shift_zone(tested.updated_at, "Asia/Tokyo")
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, tab: "calls"))
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=connection-call-line]",
               Calendar.strftime(at, "%H:%M")
             )
    end
  end

  describe "one provider" do
    setup ctx do
      MishkaAutomation.Test.AI.key_check()
      opts = [actor: ctx.admin, tenant: ctx.site.id]

      anthropic =
        model_provider!("anthropic", ~w(claude-opus-5-5 claude-sonnet-5-5), opts)

      openai = model_provider!("openai", ~w(gpt-5.5), opts)
      %{anthropic: anthropic, openai: openai}
    end

    test "draws it for a site admin, and for a master on All sites with its site", ctx do
      {:ok, view, _html} =
        live(ctx.site_conn, MishkaAutomationWeb.Routes.provider_path("anthropic"))

      assert has_element?(view, "[data-testid=provider-page] h1", "Anthropic")
      assert has_element?(view, "[data-testid=provider-state]", "Connected")

      {:ok, view, _html} = live(ctx.conn, MishkaAutomationWeb.Routes.provider_path("anthropic"))
      assert has_element?(view, "[data-testid=provider-page] h1", "Anthropic")
      assert has_element?(view, "[data-testid=provider-site]", ctx.site.name)

      {:ok, view, _html} = live(ctx.site_conn, MishkaAutomationWeb.Routes.provider_path("nope"))
      refute has_element?(view, "[data-testid=provider-stats]")
    end

    test "a kind the site has none of opens with its first step", ctx do
      {:ok, view, _html} = live(ctx.site_conn, MishkaAutomationWeb.Routes.provider_path("local"))

      assert has_element?(view, "[data-testid=provider-state]", "Not connected")
      assert has_element?(view, "[data-testid=provider-add]", "Add an address")

      view |> element("[data-testid=provider-add]") |> render_click()

      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{
        "form" => %{"address" => "http://localhost:11434/v1", "model" => "llama4:8b"}
      })

      settled(view)
      assert_patch(view, MishkaAutomationWeb.Routes.provider_path("a-model-on-your-server"))
      assert has_element?(view, "[data-testid=provider-state]", "Testing")
    end

    test "its limits are drawn with their notes and saved; one out of range is refused", ctx do
      {:ok, view, _html} =
        live(ctx.site_conn, MishkaAutomationWeb.Routes.provider_path("anthropic", "limits"))

      assert has_element?(
               view,
               "[data-testid=provider-limits]",
               words("0 means no cap of its own.")
             )

      html =
        view
        |> form("#provider-limits-0-form")
        |> render_submit(%{"form" => %{"tries" => "9", "timeout" => "4.5"}})

      assert unmarked(html) =~ "Between 0 and 5 tries."
      assert unmarked(html) =~ "A whole number is needed."
      assert limits(ctx.anthropic.provider)["tries"] == 2

      view
      |> form("#provider-limits-0-form")
      |> render_submit(%{"form" => %{"tries" => "4", "rpm" => "300", "timeout" => "60"}})

      assert unmarked(render(settled(view))) =~ "The limits of Anthropic are saved."
      saved = limits(ctx.anthropic.provider)
      assert {saved["tries"], saved["rpm"]} == {4, 300}
    end

    test "a model opens its drawer, is switched off after asking, and Undo turns it on", ctx do
      path = MishkaAutomationWeb.Routes.provider_path("anthropic", "models")
      {:ok, view, _html} = live(ctx.site_conn, path)
      model = ctx.anthropic.models["claude-opus-5-5"]
      id = model.model_id

      row = view |> element("[data-testid=provider-model]", model.name) |> render()
      assert unmarked(row) =~ Components.card_mode(:row)
      assert unmarked(row) =~ Components.pinned_actions(:row)

      assert has_element?(
               view,
               "[data-role=provider-model-actions] [data-testid=provider-model-switch-#{id}]"
             )

      assert has_element?(
               view,
               "[data-role=provider-model-actions] [data-testid=provider-model-use-#{id}]"
             )

      view |> element("[data-testid=provider-model-open-#{id}]") |> render_click()

      assert has_element?(
               view,
               "[data-testid=provider-model-drawer]",
               words("Price for 1M tokens in")
             )

      view |> element("[data-testid=provider-model-switch-#{id}]") |> render_click()
      assert unmarked(render(settled(view))) =~ "Turn off #{model.name}?"
      render_submit(view, "question_confirm", %{})
      settled(view)

      assert off?(model)
      assert has_element?(view, "[data-testid=provider-model][data-off=true]")

      view |> element("[data-testid=provider-model-use-#{id}]") |> render_click()
      assert unmarked(render(settled(view))) =~ "Turn the model on first."

      send(view.pid, {:toast_undo, {:model_on, id}})
      settled(view)
      refute off?(model)
    end

    test "a model is added by its id", ctx do
      path = MishkaAutomationWeb.Routes.provider_path("anthropic", "models")
      {:ok, view, _html} = live(ctx.site_conn, path)

      view |> element("[data-testid=provider-add-model]") |> render_click()

      view
      |> form("#provider-model-1-form")
      |> render_submit(%{"form" => %{"model_id" => "claude-haiku-5-5"}})

      settled(view)
      assert has_element?(view, "[data-testid=provider-model-testing]", "Running the test…")
      assert has_element?(view, "[data-testid=provider-model-open-claude-haiku-5-5]")
    end

    test "a model id with spaces is refused in one sentence and nothing is added", ctx do
      path = MishkaAutomationWeb.Routes.provider_path("anthropic", "models")
      {:ok, view, _html} = live(ctx.site_conn, path)
      view |> element("[data-testid=provider-add-model]") |> render_click()

      html =
        view
        |> form("#provider-model-1-form")
        |> render_submit(%{"form" => %{"model_id" => "gemini fake model"}})
        |> unmarked()

      assert html =~
               "A model id has letters, digits, dots, dashes, slashes or colons, 3 to 80 characters."

      refute html =~ "Choose A model id"
      refute has_element?(view, "[data-testid=provider-model]", "gemini fake model")
    end

    test "a refused price says a whole sentence with its limit filled in", ctx do
      path = MishkaAutomationWeb.Routes.provider_path("anthropic", "models")
      {:ok, view, _html} = live(ctx.site_conn, path)
      view |> element("[data-testid=provider-add-model]") |> render_click()

      html =
        view
        |> form("#provider-model-1-form")
        |> render_submit(%{
          "form" => %{"model_id" => "claude-new-5-5", "price_in" => "1001"}
        })
        |> unmarked()

      refute html =~ "%{max}"
      refute html =~ "Choose length"
      assert html =~ "A price from 0 to 1,000 dollars is needed."
      refute has_element?(view, "[data-testid=provider-model-open-claude-new-5-5]")
    end

    test "a key over 4096 characters is refused under its field and nothing is saved", ctx do
      {:ok, view, _html} = live(ctx.site_conn, MishkaAutomationWeb.Routes.provider_path("google"))
      view |> element("[data-testid=provider-add]") |> render_click()
      settled(view)

      html =
        view
        |> form("#provider-key-form-1-form")
        |> render_submit(%{"form" => %{"key" => String.duplicate("k", 5000)}})
        |> unmarked()

      assert html =~ "This is too long for a key."
      assert has_element?(view, "[data-testid=provider-state]", "Not connected")
    end

    test "a new key's name is one no connection of the site holds", ctx do
      MishkaAutomation.create_connection!(
        %{name: "Google key", kind: "webhook_secret", secret: @secret},
        ctx.opts
      )

      {:ok, view, _html} = live(ctx.site_conn, MishkaAutomationWeb.Routes.provider_path("google"))
      view |> element("[data-testid=provider-add]") |> render_click()
      settled(view)

      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{"form" => %{"key" => "gk-test-not-a-real-key-0001"}})

      settled(view)
      assert has_element?(view, "[data-testid=provider-state]", "Testing")
      view |> element("[data-testid=record-tabs-keys]") |> render_click()
      assert has_element?(view, "[data-testid=provider-key-row]", "Google key 2")
    end

    test "turning a model off names the jobs that use it and the ones that fall back to it",
         ctx do
      opus = ctx.anthropic.models["claude-opus-5-5"]
      sonnet = ctx.anthropic.models["claude-sonnet-5-5"]

      {:ok, 2} =
        MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, %{
          "default" => %{"model" => opus.id, "fallback" => sonnet.id},
          "writing" => %{"model" => sonnet.id, "fallback" => "stop"}
        })

      path = MishkaAutomationWeb.Routes.provider_path("anthropic", "models")
      {:ok, view, _html} = live(ctx.site_conn, path)

      view |> element("[data-testid=provider-model-switch-claude-sonnet-5-5]") |> render_click()
      text = unmarked(render(settled(view)))

      assert text =~
               "The job &quot;Writing&quot; uses it and has no fallback it can use. From the next call it stops."

      refute text =~ "uses its fallback"

      assert text =~
               "The job &quot;Default&quot; falls back to it. From the next call it stops when its own model fails."

      view |> element("[data-testid=provider-model-switch-claude-opus-5-5]") |> render_click()
      text = unmarked(render(settled(view)))

      assert text =~
               "The job &quot;Default&quot; uses it. From the next call it uses its fallback."

      refute text =~ "falls back to it"
      refute text =~ "it stops."

      view |> element("[data-testid=provider-model-switch-claude-sonnet-5-5]") |> render_click()
      settled(view)
      render_submit(view, "question_confirm", %{})
      settled(view)

      view |> element("[data-testid=provider-model-switch-claude-opus-5-5]") |> render_click()

      assert unmarked(render(settled(view))) =~
               "The job &quot;Default&quot; uses it and has no fallback it can use. From the next call it stops."
    end

    test "Turn it off asks first, then only this site has it off", ctx do
      gpt = ctx.openai.models["gpt-5.5"]
      opus = ctx.anthropic.models["claude-opus-5-5"]
      sonnet = ctx.anthropic.models["claude-sonnet-5-5"]

      {:ok, 3} =
        MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, %{
          "default" => %{"model" => opus.id, "fallback" => gpt.id},
          "fast_cheap" => %{"model" => gpt.id, "fallback" => "stop"},
          "hardest" => %{"model" => gpt.id, "fallback" => sonnet.id}
        })

      {:ok, view, _html} = live(ctx.site_conn, MishkaAutomationWeb.Routes.provider_path("openai"))

      view |> element("[data-testid=provider-off]") |> render_click()
      assert unmarked(render(settled(view))) =~ "Turn OpenAI off?"
      text = unmarked(render(view))
      assert text =~ "These jobs fall back to its models: Default."

      assert text =~
               "2 jobs use its models: Hardest work, Fast and cheap. Each one uses its fallback from the next call, and a job with no other model stops."

      assert text =~ "The key stays sealed and nothing is deleted."

      assert text =~ "Why"
      render_submit(view, "question_confirm", %{"reason" => ""})
      assert unmarked(render(settled(view))) =~ "Please say"
      render_submit(view, "question_confirm", %{"reason" => "The contract ended"})
      settled(view)

      assert Ash.get!(MishkaAutomation.ModelProvider, ctx.openai.provider.id,
               authorize?: false,
               tenant: ctx.site.id
             ).turned_off_at

      assert has_element?(view, "[data-testid=provider-on]")
    end
  end

  defp limits(provider),
    do:
      MishkaAutomation.ModelProvider
      |> Ash.get!(provider.id, authorize?: false, tenant: provider.site_id)
      |> MishkaAutomation.ModelProvider.limits()

  defp off?(model),
    do:
      not is_nil(
        Ash.get!(MishkaAutomation.Model, model.id, authorize?: false, tenant: model.site_id).off_at
      )

  describe "one plugin" do
    test "Turn it off asks first, then only this site has it off; an unknown one is not here",
         ctx do
      :ok = plug_in(Channels.event(), TestChannels, %{extension: :test_chat})
      plugin = Installed.fetch("test_chat", ctx.site.id)

      {:ok, view, _html} = live(ctx.site_conn, MishkaAutomationWeb.Routes.plugin_path(plugin.id))
      render_async(view)
      assert has_element?(view, "[data-testid=plugin-page] h1", words(plugin.title))
      refute has_element?(view, "[data-testid=record-tabs-adds-count]")
      assert has_element?(view, "[data-testid=record-tabs-events-count]")

      view |> element("[data-testid=plugin-off]") |> render_click()

      assert unmarked(render(settled(view))) =~
               "Turn off &quot;#{plugin.title}&quot; for this site?"

      render_submit(view, "question_confirm", %{})
      settled(view)

      refute Installed.on?(Installed.fetch(plugin.id, ctx.site.id), ctx.site.id)
      assert has_element?(view, "[data-testid=plugin-on]")

      {:ok, view, _html} = live(ctx.site_conn, MishkaAutomationWeb.Routes.plugin_path("nope"))
      render_async(view)
      refute has_element?(view, "[data-testid=plugin-stats]")
    end

    test "the Autonomy levels plugin's runs, runs in a row and drop are the site's trust rule",
         ctx do
      path = MishkaAutomationWeb.Routes.plugin_path("mishka_automation_trust", "settings")
      {:ok, view, _html} = live(ctx.site_conn, path)
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=plugin-settings]",
               words("The engine of Automation applies these on this site now.")
             )

      refute has_element?(view, "[data-testid=sample-chip]")
      assert has_element?(view, "[data-testid=plugin-setting]", words("failed runs in a row"))
      assert has_element?(view, "[data-testid=plugin-settings]", words("spread over at least"))

      assert has_element?(
               view,
               "[data-testid=plugin-settings]",
               words("nobody answers closes after")
             )

      for level <- 2..4,
          do:
            assert(
              has_element?(
                view,
                "[data-testid=plugin-settings]",
                words("A person checks before level #{level}")
              )
            )

      view |> element("[data-testid=plugin-settings-edit]") |> render_click()

      html =
        view
        |> form("#plugin-settings-form-1-form")
        |> render_submit(%{"form" => %{"values" => %{"runs" => "12", "drop_checks" => "0"}}})

      refused = "[data-key=drop_checks][data-refused] [role=alert]"
      assert unmarked(html) =~ "Use a whole number between 1 and 20."
      assert has_element?(view, refused)
      refute has_element?(view, "[data-key=runs] [role=alert]")

      # The focus moves to the refused input, not to the first one of the form.
      assert has_element?(view, "#plugin-settings-refused-1[phx-mounted*='data-refused']")

      view
      |> form("#plugin-settings-form-1-form")
      |> render_submit(%{
        "form" => %{
          "values" => %{"runs" => "12", "clean" => "8", "drop" => "5", "drop_checks" => "4"}
        }
      })

      settled(view)

      assert %{runs: 12, in_a_row: 8, days: 7, drop_after: 5, drop_checks: 4} =
               MishkaAutomation.Workflow.Trust.rule(ctx.site.id)

      assert has_element?(view, "[data-testid=plugin-setting]", words("5 failed runs in a row"))
    end

    test "the engine cannot be turned off", ctx do
      engine = Installed.fetch(Installed.core(), nil)

      {:ok, view, _html} = live(ctx.conn, MishkaAutomationWeb.Routes.plugin_path(engine.id))
      render_async(view)
      assert has_element?(view, "[data-testid=plugin-locked]")
      refute has_element?(view, "[data-testid=plugin-off]")
    end
  end
end
