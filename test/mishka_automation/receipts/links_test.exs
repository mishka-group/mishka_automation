# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.LinksTest do
  @moduledoc """
  "Open the record" (#82): an extension on `"automation:receipt:links"` answers the page of its
  record; a page opens in the editor, a workflow on its own page, any other record of the CMS in
  its list. A link that leaves the site is no link, neither is one to a page the person may not
  open, and a record that is gone says so.

  Not async: the hook is the node's.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Events
  alias MishkaAutomation.Receipts.Links
  alias MishkaAutomation.Test.Hooks.RecordMenu
  alias MishkaCmsCore.Runtime.Authoring.Section
  alias MishkaCmsCore.Runtime.{Layout, Page, Redirect}
  alias MishkaCmsCore.Sidebar

  @list "/admin/dashboard/runtime/redirects"
  @areas [
    "admin:dashboard:automation:*",
    "admin:dashboard:runtime:page",
    "admin:dashboard:runtime:layout",
    "admin:dashboard:runtime:redirect"
  ]

  setup do
    site = create_site!()

    %{
      site: site,
      admin: create_user_with_permissions!(@areas, site_id: site.id),
      narrow: create_user_with_permissions!([hd(@areas)], site_id: site.id),
      master: create_user_with_permissions!(@areas)
    }
  end

  defp receipt(site, resource, id) do
    %{
      site_id: site.id,
      operation: "test:record:update",
      resource: MishkaCmsCore.Agent.Receipt.public(resource),
      action: "update",
      subject_id: id
    }
  end

  defp redirect!(site) do
    Redirect
    |> Ash.Changeset.for_create(:create, %{from_path: "/old", to: "/new"}, tenant: site.id)
    |> Ash.create!(authorize?: false)
  end

  describe "an extension's answer" do
    setup ctx do
      :ok = plug_in(Events.receipt_links(), MishkaAutomation.Test.Hooks.RecordLink)
      %{asked: receipt(ctx.site, Elixir.Test.Record, "a1")}
    end

    test "is the link, with its own words", ctx do
      assert Links.link(ctx.asked, ctx.admin) == %{
               label: "Open the record",
               path: "/admin/dashboard/test/records/a1"
             }
    end

    @tag :capture_log
    test "is dropped when it leaves the site, or there is no record to open", ctx do
      assert Links.link(%{ctx.asked | subject_id: "off-site"}, ctx.admin) == nil
      assert Links.link(%{ctx.asked | subject_id: nil}, ctx.admin) == nil
    end

    test "is for who may open the page of one record, not for who may open the page above", ctx do
      :ok = plug_in(Sidebar.event(), RecordMenu)

      reader =
        create_user_with_permissions!([RecordMenu.permission() | @areas], site_id: ctx.site.id)

      assert %{path: "/admin/dashboard/test/records/a1"} = Links.link(ctx.asked, reader)
      assert Links.link(ctx.asked, ctx.admin) == nil
    end

    test "comes before the CMS's own, and a record that is gone still says so", ctx do
      page = create_page!(site_id: ctx.site.id)

      assert %{path: "/admin/dashboard/test/records/" <> _id} =
               Links.link(receipt(ctx.site, Page, page.id), ctx.admin)

      assert Links.link(receipt(ctx.site, Page, Ecto.UUID.generate()), ctx.admin) == :deleted
    end
  end

  test "a record no table shows has no link", ctx do
    assert Links.link(receipt(ctx.site, Elixir.Test.Record, "a1"), ctx.admin) == nil
    assert Links.link(receipt(ctx.site, nil, "a1"), ctx.admin) == nil
  end

  test "a page and a layout open in the editor, for a site admin and a master", ctx do
    page = create_page!(site_id: ctx.site.id)
    layout = create_layout!(site_id: ctx.site.id)

    for user <- [ctx.admin, ctx.master] do
      assert Links.link(receipt(ctx.site, Page, page.id), user) ==
               %{label: "Open the record", path: Section.editor_url("page", page.id)}

      assert %{path: path} = Links.link(receipt(ctx.site, Layout, layout.id), user)
      assert path =~ layout.id
    end
  end

  test "a workflow opens on its own page", ctx do
    workflow =
      published_workflow!([draft: trigger_draft(%{"type" => "manual"})],
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    for user <- [ctx.admin, ctx.master] do
      assert %{path: path} =
               Links.link(receipt(ctx.site, MishkaAutomation.Workflow, workflow.id), user)

      assert path == MishkaAutomationWeb.Routes.workflow_path(workflow.id)
    end
  end

  test "a record with no page of its own opens its list", ctx do
    redirect = redirect!(ctx.site)

    for user <- [ctx.admin, ctx.master] do
      assert Links.link(receipt(ctx.site, Redirect, redirect.id), user) ==
               %{label: "Open its list", path: @list}
    end
  end

  test "who may not open the page gets no link, and does not hear that the record is gone", ctx do
    page = create_page!(site_id: ctx.site.id)
    redirect = redirect!(ctx.site)

    for {resource, id} <- [{Page, page.id}, {Redirect, redirect.id}, {Page, uuid()}],
        do: assert(Links.link(receipt(ctx.site, resource, id), ctx.narrow) == nil)
  end

  test "a site admin gets no link to another site's record", ctx do
    page = create_page!()
    assert Links.link(receipt(ctx.site, Page, page.id), ctx.admin) in [nil, :deleted]
  end

  test "a deleted record says so", ctx do
    redirect = redirect!(ctx.site)
    Ash.destroy!(redirect, tenant: ctx.site.id, authorize?: false)

    for user <- [ctx.admin, ctx.master],
        do: assert(Links.link(receipt(ctx.site, Redirect, redirect.id), user) == :deleted)
  end

  test "it is one read, two when the record is gone", ctx do
    page = create_page!(site_id: ctx.site.id)
    here = receipt(ctx.site, Page, page.id)
    gone = receipt(ctx.site, Page, uuid())

    assert {%{path: _path}, ["pages"]} = queries(fn -> Links.link(here, ctx.admin) end)
    assert {:deleted, ["pages", "pages"]} = queries(fn -> Links.link(gone, ctx.admin) end)
  end

  defp uuid, do: Ecto.UUID.generate()
end
