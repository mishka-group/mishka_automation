# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SavedTemplateMenuTest do
  @moduledoc """
  The menu on a saved template's card (#110): "Rename and describe", "Update from its workflow"
  and "Remove" are shown to the person who may change it (its maker, a site admin, a master) and to
  no one else, each does its action and the gallery shows the change with no reload, and a person
  who may not, or of another site, is refused by the page and by the policies.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Template
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Templates.Index
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @root "/admin/dashboard/automation/templates"
  @areas ["admin:dashboard:automation:workflow", "admin:dashboard:automation:template"]

  @draft %{
    "meta" => %{"name" => "Call home"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "call",
        "group" => "main",
        "type" => "http",
        "name" => "Call",
        "settings" => %{"url" => "/ping", "headers" => %{"Authorization" => "Bearer abc"}}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    maker = create_user_with_permissions!(@areas, site_id: site.id)
    mate = create_user_with_permissions!(@areas, site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Content"}, opts)
    started = create_workflow!(%{project_id: project.id, name: "Call home"}, opts)
    # A draft from before a typed key was refused still holds one.
    workflow = Ash.Seed.update!(started, %{draft: @draft})

    roles =
      for user <- [maker, mate] do
        MishkaAutomation.add_member!(
          %{project_id: project.id, user_id: user.id, role: :editor},
          opts
        )
      end

    {:ok, saved} =
      MishkaAutomation.save_template(
        %{workflow_id: workflow.id, name: "Home call", description: "Calls home.", who: :site},
        actor: maker,
        tenant: site.id
      )

    %{
      admin: admin,
      maker: maker,
      mate: mate,
      opts: opts,
      roles: roles,
      workflow: workflow,
      saved: saved,
      key: "saved." <> saved.id
    }
  end

  defp open(user, query \\ "") do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), @root <> query)
    render_async(view)
    view
  end

  defp card(key), do: ~s([data-testid="template-card-#{key}"])

  # The words of the Use window's foot, so a stray rendered boolean shows.
  defp foot_words(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s|[data-testid=template-use-window] [data-role="gervaz-panel-footer"]|)
    |> LazyHTML.text()
    |> String.split()
  end

  test "the menu is on the card of the person who may change it and on no one else's", ctx do
    for user <- [ctx.maker, ctx.admin] do
      view = open(user)
      assert has_element?(view, "[data-testid=template-menu-#{ctx.saved.id}]")

      assert has_element?(
               view,
               "[data-testid=template-menu-#{ctx.saved.id}] [data-testid=record-more]"
             )

      assert has_element?(
               view,
               "[data-testid=template-menu-#{ctx.saved.id}] [data-testid=record-more-menu][role=menu]"
             )

      assert has_element?(
               view,
               "[data-testid=template-rename-#{ctx.saved.id}]",
               "Rename and describe"
             )

      assert has_element?(view, "[data-testid=template-refresh-#{ctx.saved.id}]")
      assert has_element?(view, "[data-testid=template-remove-#{ctx.saved.id}]", "Remove")
    end

    view = open(ctx.mate)
    assert has_element?(view, card(ctx.key))
    refute has_element?(view, "[data-testid=template-menu-#{ctx.saved.id}]")

    view = open(ctx.maker)
    refute has_element?(view, "[data-testid=template-menu-watch_site]")
  end

  test "a template that is not there for this person is refused whatever the event says", ctx do
    view = open(ctx.maker)
    gone = "saved." <> Ecto.UUID.generate()

    render_hook(view, "template_remove_now", %{"template" => gone})
    assert render(view) =~ "You may not change this template, or it is no longer there."
    render_hook(view, "template_refresh", %{"template" => gone})
    render_hook(view, "template_rename", %{"template" => "watch_site"})
    refute has_element?(view, "[data-testid=template-rename-window]")
    assert has_element?(view, card(ctx.key))
  end

  test "a teammate who may only use it is refused when they send the events themselves", ctx do
    view = open(ctx.mate)

    render_hook(view, "template_remove_now", %{"template" => ctx.key})
    assert render(view) =~ "You may not change this template, or it is no longer there."
    render_hook(view, "template_refresh", %{"template" => ctx.key})
    render_hook(view, "template_rename", %{"template" => ctx.key})
    refute has_element?(view, "[data-testid=template-rename-window]")

    assert {:ok, [%{name: "Home call"}]} =
             MishkaAutomation.usable_templates(%{id: ctx.saved.id},
               actor: ctx.admin,
               tenant: ctx.workflow.site_id
             )
  end

  test "Rename and describe opens its window and the card shows the new name at once", ctx do
    view = open(ctx.maker)
    ref = watch_telemetry([Template.event(:updated)])

    view |> element("[data-testid=template-rename-#{ctx.saved.id}]") |> render_click()
    assert has_element?(view, "[data-testid=template-rename-window]", "Home call")
    render_async(view)

    view
    |> element("#template-rename-#{ctx.saved.id}-0-form")
    |> render_submit(%{"form" => %{"name" => "Home check", "description" => "Pings home."}})

    saved_id = ctx.saved.id

    assert_receive {[:mishka_cms, :automation_templates, :updated], ^ref, %{count: 1},
                    %{id: ^saved_id, action: :rename}}

    render_async(view)
    assert has_element?(view, card(ctx.key), "Home check")
    assert has_element?(view, card(ctx.key), "Pings home.")
    assert render(view) =~ "was renamed."
  end

  test "Update from its workflow copies the draft again; it is disabled when the workflow is gone",
       ctx do
    changed = put_in(@draft, ["steps", Access.at(0), "name"], "Call twice")
    {:ok, _workflow} = MishkaAutomation.save_draft(ctx.workflow, changed, ctx.opts)
    view = open(ctx.maker)
    refute render(view) =~ "Call twice"

    view |> element("[data-testid=template-refresh-#{ctx.saved.id}]") |> render_click()
    render_async(view)

    assert render(view) =~ "was updated from its workflow."

    assert {:ok, %{steps: [%{name: "Call twice"}]}} =
             Template.fetch(ctx.key, %{actor: ctx.maker, site_id: ctx.workflow.site_id})

    MishkaAutomation.destroy_workflow!(ctx.workflow, ctx.opts)
    view = open(ctx.maker)

    assert has_element?(view, "[data-testid=template-refresh-#{ctx.saved.id}][disabled]")
    assert has_element?(view, "[data-testid=template-refresh-#{ctx.saved.id}]", "is gone")
  end

  test "Update from its workflow is disabled with its reason for a person who may not read it",
       ctx do
    MishkaAutomation.remove_member!(hd(ctx.roles), ctx.opts)
    view = open(ctx.maker)

    assert has_element?(view, "[data-testid=template-refresh-#{ctx.saved.id}][disabled]")

    assert has_element?(
             view,
             "[data-testid=template-refresh-#{ctx.saved.id}]",
             "You may not read the workflow it was saved from."
           )
  end

  test "Remove asks first, then the card is gone with no reload and the choice moves on", ctx do
    view = open(ctx.maker, "?template=#{ctx.key}")
    ref = watch_telemetry([Template.event(:removed)])
    assert has_element?(view, card(ctx.key), words("In setup →"))

    view |> element("[data-testid=template-remove-#{ctx.saved.id}]") |> render_click()
    assert unmarked(render(view)) =~ ~s(Remove &quot;Home call&quot;?)
    assert has_element?(view, card(ctx.key))

    render_submit(view, "question_confirm", %{})
    saved_id = ctx.saved.id

    assert_receive {[:mishka_cms, :automation_templates, :removed], ^ref, %{count: 1},
                    %{id: ^saved_id, action: :destroy}}

    render_async(view)
    refute has_element?(view, card(ctx.key))
    assert_patch(view, @root)
    refute has_element?(view, "[data-testid=template-setup]", words("Home call"))
    assert :error = Template.fetch(ctx.key, %{actor: ctx.admin, site_id: ctx.workflow.site_id})
  end

  describe "the Use window's head" do
    test "its foot holds its two buttons and nothing else, a saved template's and a built-in one's",
         ctx do
      for view <- [
            open(ctx.maker, "?template=#{ctx.key}&use=1"),
            open(ctx.admin, "?template=watch_site&use=1")
          ] do
        words = foot_words(view)

        assert Enum.join(words, " ") ==
                 "Set up step by step Create and open in the builder"

        refute "false" in words
        refute "true" in words
      end
    end

    test "Edit beside the close button opens Rename and describe for who may change it", ctx do
      view = open(ctx.maker, "?template=#{ctx.key}&use=1")
      refute has_element?(view, "[data-testid=template-use-window]", "Built in")
      view |> element("[data-testid=template-use-edit]") |> render_click()
      assert has_element?(view, "[data-testid=template-rename-window]", "Home call")
      render_async(view)

      view
      |> element("#template-rename-#{ctx.saved.id}-0-form")
      |> render_submit(%{"form" => %{"name" => "Home call, edited"}})

      assert has_element?(view, "[data-testid=template-use-window]", "Home call, edited")

      mate = open(ctx.mate, "?template=#{ctx.key}&use=1")
      refute has_element?(mate, "[data-testid=template-use-edit]")
    end

    test "a template of code says Built in and has no Edit", ctx do
      view = open(ctx.admin, "?template=watch_site&use=1")
      assert has_element?(view, "[data-testid=template-use-window]", "Built in")
      refute has_element?(view, "[data-testid=template-use-edit]")
    end
  end

  describe "another tab" do
    test "a template removed elsewhere leaves the gallery at once, and Use on it is refused",
         ctx do
      view = open(ctx.maker, "?template=watch_site&step=2")
      ref = watch_telemetry([LivePage.settled_event()])
      assert has_element?(view, card(ctx.key))

      :ok =
        MishkaAutomation.destroy_saved_template(ctx.saved, actor: ctx.maker, tenant: ctx.site.id)

      assert_receive {[:mishka_cms, :live_page, :settled], ^ref, _counts, %{page: Index}}
      render_async(view)
      refute has_element?(view, card(ctx.key))

      render_hook(view, "use", %{"template" => ctx.key})

      assert render(view) =~ "This template is no longer there."
      refute has_element?(view, "[data-testid=template-use-window]")
      assert_patch(view, @root)
    end

    test "an address naming a template that is gone opens no other template's window", ctx do
      :ok =
        MishkaAutomation.destroy_saved_template(ctx.saved, actor: ctx.maker, tenant: ctx.site.id)

      conn = log_in(build_conn_for_host(), ctx.maker)

      assert {:error, {:live_redirect, %{to: @root, flash: flash}}} =
               live(conn, @root <> "?template=#{ctx.key}&use=1&step=2")

      assert flash["error"] == "This template is no longer there."
    end

    test "the chosen template removed elsewhere is no longer offered in the panel", ctx do
      view = open(ctx.maker, "?template=#{ctx.key}&step=2")
      ref = watch_telemetry([LivePage.settled_event()])
      assert has_element?(view, card(ctx.key), "In setup →")

      :ok =
        MishkaAutomation.destroy_saved_template(ctx.saved, actor: ctx.maker, tenant: ctx.site.id)

      assert_receive {[:mishka_cms, :live_page, :settled], ^ref, _counts, %{page: Index}}
      assert_patch(view, @root)
      render_async(view)
      refute has_element?(view, card(ctx.key))
      refute has_element?(view, "[data-testid=template-setup]", "Home call")
      assert render(view) =~ "This template is no longer there."
    end

    test "a rename elsewhere shows on the card without a reload", ctx do
      view = open(ctx.maker)
      ref = watch_telemetry([LivePage.settled_event()])

      {:ok, _row} =
        MishkaAutomation.rename_saved_template(ctx.saved, %{name: "Home check"},
          actor: ctx.maker,
          tenant: ctx.site.id
        )

      assert_receive {[:mishka_cms, :live_page, :settled], ^ref, _counts, %{page: Index}}
      render_async(view)
      assert has_element?(view, card(ctx.key), "Home check")
    end

    test "a template a master saves on the site reaches an open gallery of that site", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(ctx.maker)
      ref = watch_telemetry([LivePage.settled_event()])

      {:ok, masters} =
        MishkaAutomation.master_save_template(
          %{
            site_id: ctx.workflow.site_id,
            workflow_id: ctx.workflow.id,
            name: "A master's",
            who: :site
          },
          actor: master
        )

      assert_receive {[:mishka_cms, :live_page, :settled], ^ref, _counts, %{page: Index}}
      render_async(view)
      assert has_element?(view, card("saved." <> masters.id), "A master's")
    end

    test "a template saved on another site is not announced to this site's gallery", ctx do
      other = create_site!()
      own = MishkaAutomation.Topics.templates(ctx.workflow.site_id)
      [theirs] = MishkaAutomation.Topics.templates(other.id)
      Enum.each([theirs | own], &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))

      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
      opts = [actor: admin, tenant: other.id]
      project = create_project!(%{name: "Other"}, opts)
      workflow = create_workflow!(%{project_id: project.id, name: "Call home"}, opts)

      {:ok, _saved} =
        MishkaAutomation.save_template(
          %{workflow_id: workflow.id, name: "Theirs", who: :site},
          opts
        )

      assert_receive %Phoenix.Socket.Broadcast{topic: ^theirs}

      refute_received %Phoenix.Socket.Broadcast{
        payload: %{resource: MishkaAutomation.SavedTemplate}
      }
    end
  end
end
