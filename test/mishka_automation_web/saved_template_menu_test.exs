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
    workflow = create_workflow!(%{project_id: project.id, draft: @draft}, opts)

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
        actor: maker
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

  test "the menu is on the card of the person who may change it and on no one else's", ctx do
    for user <- [ctx.maker, ctx.admin] do
      view = open(user)
      assert has_element?(view, "[data-testid=template-menu-#{ctx.saved.id}]")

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
             MishkaAutomation.usable_templates(%{site_id: ctx.workflow.site_id, id: ctx.saved.id},
               actor: ctx.admin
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
    assert has_element?(view, card(ctx.key), "In setup →")

    view |> element("[data-testid=template-remove-#{ctx.saved.id}]") |> render_click()
    assert render(view) =~ ~s(Remove &quot;Home call&quot;?)
    assert has_element?(view, card(ctx.key))

    render_submit(view, "question_confirm", %{})
    saved_id = ctx.saved.id

    assert_receive {[:mishka_cms, :automation_templates, :removed], ^ref, %{count: 1},
                    %{id: ^saved_id, action: :destroy}}

    render_async(view)
    refute has_element?(view, card(ctx.key))
    assert_patch(view, @root)
    refute has_element?(view, "[data-testid=template-setup]", "Home call")
    assert :error = Template.fetch(ctx.key, %{actor: ctx.admin, site_id: ctx.workflow.site_id})
  end
end
