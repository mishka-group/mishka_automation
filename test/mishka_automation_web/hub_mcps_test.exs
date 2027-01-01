# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubMcpsTest do
  @moduledoc """
  The hub page's MCPs (#188, stage 4): the built-in cards count their people and calls today, the
  "Made here" table keeps to the reader's site and follows a change live, New MCP makes one from
  the tools a person ticks and opens its page, Pause has Undo, Remove asks why and ends its keys,
  the people picker never lists another site's accounts, and the key form lists every MCP.
  """
  use MishkaAutomation.Test.HubPageCase

  import ExUnit.CaptureLog

  require Ash.Query

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.{HubClient, HubMcp}
  alias MishkaAutomation.Test.Hub
  alias MishkaCmsCore.Accounts.AdminSite

  @tool "workflows.read"

  defp mcp!(ctx, attrs) do
    {actor, attrs} = Keyword.pop(attrs, :actor, ctx.site_admin)
    Hub.hub_mcp!(attrs ++ [actor: actor, tenant: ctx.site.id])
  end

  defp archive!(mcp, actor, why) do
    mcp
    |> Ash.Changeset.for_destroy(:remove, %{why: why}, actor: actor, tenant: mcp.site_id)
    |> Ash.destroy!()
  end

  defp open_new(view) do
    view |> element("[data-testid=hub-mcp-new]") |> render_click()
    render_async(view)
    view
  end

  defp tick(view, tool) do
    view |> element("[data-testid=tools-pick-search]") |> render_change(%{"tools_q" => tool})
    view |> element("[data-testid=tools-pick-row][data-tool='#{tool}']") |> render_click()
  end

  defp save(view, params) do
    view
    |> form("[id^=hub-mcp-form] form")
    |> render_submit(%{"form" => params})
  end

  defp row(key), do: "[data-testid=hub-mcp-row][data-key='#{key}']"

  describe "the built-in cards" do
    test "each card opens its MCP and counts its people and calls today", ctx do
      hub_key!(ctx, name: "two", group: "read")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert has_element?(
               view,
               "[data-testid=hub-group-read] [data-testid=hub-group-numbers][data-people='1']"
             )

      assert has_element?(
               view,
               "[data-testid=hub-group-dev] [data-testid=hub-group-numbers][data-people='0'][data-calls='0']"
             )
    end
  end

  describe "Made here" do
    test "a site admin sees only their site's MCPs, a master on All sites every site's with its site",
         ctx do
      mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      Hub.hub_mcp!(
        key: "far",
        name: "Far away",
        site_id: other.id,
        actor: ctx.master,
        tenant: other.id
      )

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      assert has_element?(view, "[data-testid=hub-mcp-name]", "Shop helper")
      refute has_element?(view, "[data-testid=hub-mcp-name]", "Far away")
      assert has_element?(view, row("shop") <> " [data-testid=hub-mcp-address]", "/mcp/shop")

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn)
      assert has_element?(view, "[data-testid=hub-mcp-name]", "Shop helper")
      assert has_element?(view, "[data-testid=hub-mcp-name]", "Far away")
      assert has_element?(view, row("far") <> " [data-testid=hub-mcp-site]")
    end

    test "a row counts the keys on it, and the tabs count On and Paused", ctx do
      mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      mcp!(ctx, key: "quiet", name: "Quiet one", tools: [@tool])
      hub_key!(ctx, name: "on-shop", group: mcp.key)
      hub_key!(ctx, name: "on-shop-2", group: mcp.key)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      assert has_element?(view, row("shop") <> " [data-testid=hub-mcp-keys]", "2")
      assert has_element?(view, row("quiet") <> " [data-testid=hub-mcp-keys]", "none")
      assert has_element?(view, "[data-testid=hub-mcp-segment-on]", "2")
      assert has_element?(view, "[data-testid=hub-mcp-segment-paused]", "0")
    end

    test "a row's Open, Pause and Archive are icon buttons, each named for the MCP with a tooltip",
         ctx do
      mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      for {id, word} <- [
            {"hub-mcp-open", "Open"},
            {"hub-mcp-pause", "Pause"},
            {"hub-mcp-remove", "Archive"}
          ] do
        button = row("shop") <> " [data-testid=#{id}]"

        assert view
               |> element(button)
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.attribute("aria-label")
               |> Enum.map(&String.replace(&1, ["\u2068", "\u2069"], "")) == [
                 ~s(#{word} "Shop helper")
               ]

        assert has_element?(view, button <> "[title=#{word}]")

        assert view
               |> element(button)
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.text()
               |> String.trim() == ""
      end

      header = view |> element("[data-testid=hub-mcp-table]") |> render()
      assert header =~ "Calls today"
      refute header =~ "UTC"
    end

    test "Pause stops it at once, its row says Resume, and Undo resumes it", ctx do
      mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view |> element(row("shop") <> " [data-testid=hub-mcp-pause]") |> render_click()
      assert Ash.get!(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false).paused_at
      assert has_element?(view, row("shop") <> " [data-testid=hub-mcp-state]", "Paused")
      assert has_element?(view, row("shop") <> " [data-testid=hub-mcp-resume][title=Resume]")

      send(view.pid, {:toast_undo, {:hub_mcp_resume, mcp.id}})
      render(view)
      refute Ash.get!(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false).paused_at
    end

    test "a second Pause, or a Resume of one not paused, does nothing: no error, one toast",
         ctx do
      mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      {:ok, other, _html} = open_hub(ctx.site_admin_conn)

      log =
        capture_log(fn ->
          view |> element(row("shop") <> " [data-testid=hub-mcp-pause]") |> render_click()

          assert %HubMcp{paused_at: %DateTime{} = paused} =
                   Ash.get!(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false)

          render_click(other, "hub_mcp_pause", %{"id" => mcp.id})
          refute render(other) =~ "It could not be paused."

          assert Ash.get!(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false).paused_at ==
                   paused

          render_click(view, "hub_mcp_resume", %{"id" => mcp.id})
          render_click(other, "hub_mcp_resume", %{"id" => mcp.id})
          refute render(other) =~ "It could not be resumed."
        end)

      refute log =~ "[error]"
      refute Ash.get!(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false).paused_at
    end

    test "Remove says how many keys it ends, needs a reason, and revokes them", ctx do
      mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      key = hub_key!(ctx, name: "on-shop", group: mcp.key)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view |> element(row("shop") <> " [data-testid=hub-mcp-remove]") |> render_click()

      question =
        view
        |> render()
        |> String.replace(["\u2068", "\u2069"], "")
        |> String.replace("&quot;", ~s("))

      assert question =~ "1 live key"
      assert question =~ ~s(Archive "Shop helper"?)
      assert question =~ "Archive it"
      assert question =~ "where it can be restored"
      refute question =~ ~s(Delete "Shop helper"?)
      refute question =~ "Delete it"

      render_submit(view, "question_confirm", %{"reason" => ""})
      assert Ash.get(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false) |> elem(0) == :ok

      render_submit(view, "question_confirm", %{"reason" => "The shop closed"})
      assert {:error, _gone} = Ash.get(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false)

      assert %{archived_at: %DateTime{}} =
               Ash.get!(HubMcp, mcp.id, action: :archived, tenant: ctx.site.id, authorize?: false)

      assert Ash.get!(HubClient, key.id, tenant: ctx.site.id, authorize?: false).revoked_at
      refute has_element?(view, "[data-testid=hub-mcp-name]", "Shop helper")
    end

    test "Archived lists an archived MCP; Restore brings it back paused; its site admin deletes it permanently",
         ctx do
      mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      archive!(mcp, ctx.site_admin, "Closed")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      refute has_element?(view, row("shop"))
      assert view |> element("[data-testid=hub-mcp-segment-all]") |> render() =~ ~r/>\s*0\s*</

      assert view |> element("[data-testid=hub-mcp-segment-archived]") |> render() =~ "Archived"
      view |> element("[data-testid=hub-mcp-segment-archived]") |> render_click()
      render_async(view)
      assert has_element?(view, row("shop") <> "[data-state=archived]")
      assert has_element?(view, row("shop") <> " [data-testid=hub-mcp-state]", "Archived")
      assert has_element?(view, row("shop") <> " [data-testid=hub-mcp-restore]")
      assert has_element?(view, row("shop") <> " [data-testid=hub-mcp-permanent-destroy]")
      refute has_element?(view, row("shop") <> " [data-testid=hub-mcp-open]")

      view |> element(row("shop") <> " [data-testid=hub-mcp-restore]") |> render_click()
      restored = Ash.get!(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false)
      assert is_nil(restored.archived_at) and restored.paused_at

      archive!(restored, ctx.site_admin, "Again")
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> element("[data-testid=hub-mcp-segment-archived]") |> render_click()
      render_async(view)
      view |> element(row("shop") <> " [data-testid=hub-mcp-permanent-destroy]") |> render_click()
      assert render(view) =~ "This cannot be taken back"
      render_submit(view, "question_confirm", %{})
      assert render(view) =~ "deleted permanently"

      assert {:error, _gone} =
               Ash.get(HubMcp, mcp.id, action: :archived, tenant: ctx.site.id, authorize?: false)
    end

    test "a master on All sites deletes an archived MCP of any site permanently, its site named",
         ctx do
      mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      archive!(mcp, ctx.site_admin, "Closed")
      :ok = AdminSite.keep(ctx.master, AdminSite.all())

      {:ok, view, _html} = open_hub(ctx.master_conn)
      view |> element("[data-testid=hub-mcp-segment-archived]") |> render_click()
      render_async(view)
      assert has_element?(view, row("shop") <> " [data-testid=hub-mcp-site]", ctx.site.name)
      view |> element(row("shop") <> " [data-testid=hub-mcp-permanent-destroy]") |> render_click()
      assert MishkaCmsCore.Test.Text.unmarked(render(view)) =~ "of #{ctx.site.name}?"
      render_submit(view, "question_confirm", %{})

      assert {:error, _gone} =
               Ash.get(HubMcp, mcp.id, action: :archived, tenant: ctx.site.id, authorize?: false)
    end

    test "a site admin cannot delete another site's archived MCP permanently", ctx do
      other = MishkaCmsCore.Test.Factory.create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      elsewhere =
        create_user_with_permissions!(MishkaAutomation.Test.HubPageCase.admin_permissions(),
          site_id: other.id
        )

      theirs = Hub.hub_mcp!(key: "theirs", name: "Theirs", actor: elsewhere, tenant: other.id)
      archive!(theirs, elsewhere, "Closed")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      render_click(view, "hub_mcp_ask_permanent_destroy", %{"id" => theirs.id})
      refute render(view) =~ "This cannot be taken back"
      render_click(view, "hub_mcp_permanent_destroy", %{"id" => theirs.id})
      assert render(view) =~ "It could not be deleted permanently."

      archived =
        Ash.get!(HubMcp, theirs.id, action: :archived, tenant: other.id, authorize?: false)

      assert {:error, %Ash.Error.Forbidden{}} =
               archived
               |> Ash.Changeset.for_destroy(:permanent_destroy, %{},
                 actor: ctx.site_admin,
                 tenant: other.id
               )
               |> Ash.destroy()

      assert {:ok, _kept} =
               Ash.get(HubMcp, theirs.id, action: :archived, tenant: other.id, authorize?: false)
    end

    test "a holder of the hub without its manage area sees the list but no New, Pause or Remove",
         ctx do
      mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      {:ok, view, _html} = open_hub(log_in(build_conn_for_host(), reader))
      assert has_element?(view, "[data-testid=hub-mcp-name]", "Shop helper")
      refute has_element?(view, "[data-testid=hub-mcp-new]")
      refute has_element?(view, "[data-testid=hub-mcp-pause]")
      refute has_element?(view, "[data-testid=hub-mcp-remove]")
    end
  end

  describe "New MCP" do
    test "with the window open the page binds no key a person types with, and a tool row is a button, never a submit",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      html = view |> open_new() |> render() |> LazyHTML.from_fragment()

      keys =
        html
        |> LazyHTML.query("[phx-window-keydown], [phx-keydown], [phx-window-keyup], [phx-keyup]")
        |> LazyHTML.attribute("phx-key")
        |> Enum.map(&String.downcase/1)

      refute Enum.any?(keys, &(&1 =~ ~r/^(enter|.)$/u))

      rows = LazyHTML.query(html, "[data-testid=tools-pick-row]")
      refute Enum.empty?(rows)
      assert rows |> LazyHTML.attribute("type") |> Enum.uniq() == ["button"]
      assert rows |> LazyHTML.attribute("role") |> Enum.uniq() == ["checkbox"]
    end

    test "a site admin ticks tools, saves, and lands on its page", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)

      tick(view, @tool)
      assert has_element?(view, "[data-testid=tools-pick-count]", "1")

      save(view, %{
        "name" => "Shop helper",
        "key" => "shop",
        "summary" => "Reads runs",
        "access" => "staff"
      })

      {to, _flash} = assert_redirect(view)
      assert to =~ "/automation/hub/mcps/shop"
      mcp = Ash.read_one!(HubMcp, tenant: ctx.site.id, authorize?: false)
      assert {mcp.key, mcp.tools, mcp.reads_only, mcp.access} == {"shop", [@tool], true, :staff}
    end

    test "one made in another tab is on the open list without a reload", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      refute has_element?(view, "[data-testid=hub-mcp-row][data-key=shop]")

      settled(view, fn ->
        Hub.hub_mcp!(key: "shop", tools: [@tool], actor: ctx.site_admin, tenant: ctx.site.id)
      end)

      assert has_element?(view, "[data-testid=hub-mcp-row][data-key=shop]")
    end

    test "a master on All sites picks the site first, and the MCP is that site's", ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      :ok = AdminSite.keep(ctx.master, AdminSite.all())

      {:ok, view, _html} = open_hub(ctx.master_conn)
      open_new(view)
      # Its tools are the picked site's, so none can be ticked before one is picked.
      refute has_element?(view, "[data-testid=tools-pick-row]")

      view
      |> element("[id^=search-select-hub-mcp-form][id$=-site_id]")
      |> render_hook("relation_select", %{
        "filter" => "site_id",
        "id" => other.id,
        "label" => other.name
      })

      tick(view, @tool)
      fields = %{"name" => "Shop helper", "key" => "shop", "access" => "staff"}
      save(view, fields)
      {to, _flash} = assert_redirect(view)
      assert to =~ "/automation/hub/mcps/shop"

      assert [%{key: "shop", tools: [@tool]}] =
               Ash.read!(HubMcp, tenant: other.id, authorize?: false)

      assert Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false) == []
    end

    test "the picker finds by name and by what a tool does, narrows, pages and keeps its ticks",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)

      rows = fn ->
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=tools-pick-row]")
        |> Enum.map(&LazyHTML.attribute(&1, "data-tool"))
        |> List.flatten()
      end

      search =
        &(view |> element("[data-testid=tools-pick-search]") |> render_change(%{"tools_q" => &1}))

      assert length(rows.()) == 10
      assert has_element?(view, "[data-testid=tools-pick-next]")

      tick(view, @tool)
      search.("")
      view |> element("[data-testid=tools-pick-next]") |> render_click()
      refute @tool in rows.()
      assert has_element?(view, "[data-testid=tools-pick-count]", "1")

      search.("draft of a workflow")
      assert "workflows.draft" in rows.()

      # What a tool is called finds it before what another is said to do.
      search.("draft")
      assert hd(rows.()) == "workflows.draft"
      assert Enum.all?(rows.(), &(&1 =~ "draft"))

      search.("")
      view |> element("[data-testid=tools-pick-reads]") |> render_click()
      reads = for %{risk: :read, name: name} <- Catalog.tools(), into: MapSet.new(), do: name
      assert rows.() != [] and Enum.all?(rows.(), &MapSet.member?(reads, &1))

      view
      |> element("[data-testid=tools-pick-source][data-source='Mishka Automation']")
      |> render_click()

      ours =
        for %{app: :mishka_automation, name: name} <- Catalog.tools(),
            into: MapSet.new(),
            do: name

      assert Enum.all?(rows.(), &(MapSet.member?(ours, &1) and MapSet.member?(reads, &1)))

      search.(@tool)

      assert has_element?(
               view,
               "[data-testid=tools-pick-row][data-tool='#{@tool}'][aria-checked=true]"
             )

      view |> element("[data-testid=tools-pick-drop]") |> render_click()
      assert has_element?(view, "[data-testid=tools-pick-count]", "0")
    end

    test "a tick keeps the list the same node: its id, its rows and its place among its siblings stay",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)

      shape = fn ->
        picker =
          view |> element("[data-testid=tools-pick]") |> render() |> LazyHTML.from_fragment()

        kids =
          picker |> LazyHTML.query("[data-testid=tools-pick] > *") |> LazyHTML.attribute("id")

        rows =
          picker |> LazyHTML.query("[data-testid=tools-pick-row]") |> LazyHTML.attribute("id")

        values = LazyHTML.query(picker, "[data-testid=tools-pick-values] input")
        {kids, rows, Enum.count(values)}
      end

      {kids, rows, values} = shape.()
      [first | _rest] = rows

      view |> element("##{first}") |> render_click()

      assert {^kids, ^rows, picked} = shape.()
      assert picked == values + 1
      assert has_element?(view, "##{first}[aria-checked=true]")
      assert Enum.count(rows, &has_element?(view, "##{&1}[aria-checked=true]")) == 1
    end

    test "the source chips carry the short names of What an agent may do", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)

      chip =
        view
        |> element("[data-testid=tools-pick-source][data-source='Mishka Automation']")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()

      assert chip =~ ~r/^\s*Automation\s+\d+\s*$/
    end

    test "a search, Only reads and a page change read nothing from the database", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)

      {_result, read} =
        queries(fn ->
          view
          |> element("[data-testid=tools-pick-search]")
          |> render_change(%{"tools_q" => "read"})

          view |> element("[data-testid=tools-pick-reads]") |> render_click()
        end)

      assert read == []
    end

    test "with no tool ticked or a bad address it says why and makes nothing", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)

      save(view, %{"name" => "Shop", "key" => "Shop Helper!", "access" => "staff"})
      assert has_element?(view, "#hub-mcp-window", "Small letters, digits, _ and -")

      assert has_element?(
               view,
               "#hub-mcp-window",
               "Pick at least one tool, a whole extension, a group or a server."
             )

      assert Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false) == []
    end

    test "with no tool ticked its sentence is said at the top of the Tools picker, not under it",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)

      save(view, %{"name" => "Shop", "key" => "shop", "access" => "staff"})

      assert has_element?(
               view,
               "[id$=-tools-pick] > [data-testid=tools-pick-values] + [data-testid=tools-pick-errors][role=alert]",
               "Pick at least one tool, a whole extension, a group or a server."
             )

      assert has_element?(
               view,
               ~S{div[class*="[&:has([data-role=automation-tools-pick])>[data-invalid]~div]:hidden"] [id$=-tools-pick]}
             )
    end

    test "Read only that leaves it no tool is said on the Read only switch, in view", ctx do
      %{name: write} =
        Catalog.tools()
        |> Catalog.on_site(ctx.site.id)
        |> Catalog.seen_by(ctx.site_admin)
        |> Enum.find(&(&1.risk != :read))

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)
      tick(view, write)

      save(view, %{"name" => "Writes", "key" => "writes", "access" => "staff"})

      refute has_element?(view, "[data-testid=tools-pick-errors]")

      assert has_element?(
               view,
               ~S{div:has(> [data-invalid] input[name="form[reads_only]"])},
               "Read only leaves it none."
             )

      assert Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false) == []
    end

    test "an address taken by a built-in MCP is refused", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)
      tick(view, @tool)

      save(view, %{"name" => "Mine", "key" => "read", "access" => "staff"})
      assert has_element?(view, "#hub-mcp-window", "one of the hub's own addresses")
      assert Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false) == []
    end

    test "Only the people I list: the picker lists this site's people only, and they go on its list",
         ctx do
      here =
        create_user_with_permissions!(["admin:dashboard:automation:hub"], site_id: ctx.site.id)

      other = create_site!()
      far = create_user_with_permissions!(["admin:dashboard:automation:hub"], site_id: other.id)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_new(view)
      tick(view, @tool)

      view
      |> form("[id^=hub-mcp-form] form")
      |> render_change(%{"form" => %{"access" => "people"}})

      picker = "[id^=multi-select-hub-mcp-form][id$=-people]"

      search =
        &render_hook(element(view, picker), "relation_search", %{
          "filter" => "people",
          "value" => &1
        })

      search.(to_string(far.email))
      refute has_element?(view, picker, MishkaAutomation.People.display(far.email))
      search.(to_string(here.email))
      assert has_element?(view, picker, MishkaAutomation.People.display(here.email))
      refute has_element?(view, picker <> " [role=option]", "@")

      view
      |> element(picker)
      |> render_hook("relation_toggle", %{
        "filter" => "people",
        "id" => here.id,
        "label" => to_string(here.email)
      })

      save(view, %{"name" => "Few", "key" => "few", "access" => "people"})
      assert_redirect(view)

      mcp =
        HubMcp
        |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
        |> Ash.load!(:people, authorize?: false)

      assert mcp.access == :people
      assert Enum.map(mcp.people, & &1.user_id) == [here.id]
    end

    test "a master on a site makes one for that site", ctx do
      {:ok, view, _html} = open_hub(ctx.master_conn)
      open_new(view)
      tick(view, @tool)

      save(view, %{"name" => "Master made", "key" => "mm", "access" => "everyone"})
      {to, _flash} = assert_redirect(view)

      assert to =~ "/automation/hub/mcps/mm"

      assert %HubMcp{access: :everyone} =
               Ash.read_one!(HubMcp, tenant: ctx.site.id, authorize?: false)
    end

    test "How tools are sent: a site admin and a master each pick Always search or Always the full list",
         ctx do
      for {conn, key, mode} <- [
            {ctx.site_admin_conn, "by-admin", "search"},
            {ctx.master_conn, "by-master", "full"}
          ] do
        {:ok, view, _html} = open_hub(conn)
        html = view |> open_new() |> render()

        for choice <- ~w(auto search full) do
          assert html =~
                   ~r/name="form\[list_mode\]"[^>]*value="#{choice}"|value="#{choice}"[^>]*name="form\[list_mode\]"/
        end

        tick(view, @tool)
        save(view, %{"name" => key, "key" => key, "access" => "staff", "list_mode" => mode})
        assert_redirect(view)
      end

      modes =
        HubMcp
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Map.new(&{&1.key, &1.list_mode})

      assert modes == %{"by-admin" => :search, "by-master" => :full}
    end

    test "the access cards are staff, chosen people, everyone, and open unless a master closed the site",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      html = view |> open_new() |> render()

      for access <- ~w(staff people everyone open) do
        assert html =~ ~s(value="#{access}")
      end

      refute has_element?(view, ~s(input[value="open"][disabled]))

      MishkaAutomation.Test.HubOpenCase.close_site!(ctx.site.id, ctx.master)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> open_new() |> render()

      assert has_element?(view, ~s(input[value="open"][disabled]))
    end
  end

  describe "the key form" do
    test "it lists the built-in MCPs and the ones made here, and a key goes on a made one", ctx do
      mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      render_async(view)
      picker = "[id^=search-select-hub-key-form][id$=-group]"
      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "group"})
      listed = view |> element(picker) |> render()
      assert listed =~ "Built in"
      assert listed =~ "Made here"
      assert listed =~ "Shop helper"

      view
      |> element(picker)
      |> render_hook("relation_select", %{
        "filter" => "group",
        "id" => "shop",
        "label" => "Shop helper"
      })

      view
      |> form("[id^=hub-key-form] form")
      |> render_submit(%{"form" => %{"name" => "on-shop", "calls_a_minute" => "60"}})

      assert has_element?(view, "[data-testid=hub-key-token]")

      assert %HubClient{group: "shop"} =
               HubClient
               |> Ash.Query.filter(name == "on-shop")
               |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    end

    # Escape keeps the focus in the box, and LiveView keeps a focused box's typed text, so the
    # gervaz hook writes this label back as it closes the list without a pick.
    test "its MCP box carries the picked label to put back when a list closes without a pick",
         ctx do
      mcp!(ctx, key: "shop", name: "Shop helper", tools: [@tool])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      render_async(view)
      picker = "[id^=search-select-hub-key-form][id$=-group]"
      box = picker <> " input[role=combobox]"

      view
      |> element(picker)
      |> render_hook("relation_select", %{
        "filter" => "group",
        "id" => "shop",
        "label" => "Shop helper"
      })

      assert has_element?(view, box <> "[data-label='Shop helper']")

      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "group"})
      view |> element(picker) |> render_hook("relation_close_dropdown", %{"filter" => "group"})

      assert has_element?(view, box <> "[data-label='Shop helper'][value='Shop helper']")
    end
  end

  describe "connect an agent" do
    test "the address card's picker shows the chosen agent's setup for the address", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert has_element?(view, "[data-testid=hub-connect][data-agent=claude_code]")
      view |> element("[data-testid=hub-connect-agent-codex]") |> render_click()
      assert has_element?(view, "[data-testid=hub-connect][data-agent=codex]")

      assert has_element?(
               view,
               "[data-testid=hub-connect-text]",
               "codex mcp add #{MishkaAutomation.Hub.Connect.client_name(ctx.site.id, "all")} --url #{hub_address(ctx.site, "all")}"
             )

      view |> element("[data-testid=hub-connect-way-key]") |> render_click()
      assert has_element?(view, "[data-testid=hub-connect-text]", "bearer_token_env_var")
    end

    test "the badge counts the servers that answer", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      badge = view |> element("[data-testid=hub-address-health]") |> render()
      [_all, answer, servers] = Regex.run(~r/data-answer="(\d+)".*data-servers="(\d+)"/s, badge)
      assert answer == servers
    end
  end
end
