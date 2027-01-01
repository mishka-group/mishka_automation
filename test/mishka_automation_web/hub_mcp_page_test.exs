# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubMcpPageTest do
  @moduledoc """
  One MCP's page (#188, stage 5): a built-in MCP opens read only; a made one shows its tools and
  what a chosen person gets of them, its list of people (put on and taken off with Undo), its keys
  (a new one made here, shown once with each agent's setup), its calls and how to connect. Another
  site's MCP and an unknown key read as not here; a master opens any site's.
  """
  use MishkaAutomation.Test.HubPageCase

  require Ash.Query

  alias MishkaAutomation.Hub.{Call, Caller}
  alias MishkaAutomation.Hub.Page.McpPage
  alias MishkaAutomation.Hub.Protocol.Full
  alias MishkaAutomation.{HubClient, HubMcp, HubMcpPerson, People, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hub
  alias MishkaAutomationWeb.Hub.McpTabs
  alias MishkaCmsCore.Accounts.AdminSite

  @tool "workflows.read"

  defp mcp!(ctx, attrs) do
    {actor, attrs} = Keyword.pop(attrs, :actor, ctx.site_admin)

    Hub.hub_mcp!(
      [key: "shop", name: "Shop helper", tools: [@tool]]
      |> Keyword.merge(attrs)
      |> Keyword.merge(actor: actor, tenant: ctx.site.id)
    )
  end

  defp tool, do: Tools.of(@tool)

  defp person!(ctx, permissions \\ ["admin:dashboard:automation:hub:keys"]),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp caller(client, user) do
    {:ok, caller} =
      Caller.builder(%{
        user: user,
        site_id: client.site_id,
        client_id: client.id,
        client_name: client.name,
        group: client.group,
        read_only: client.read_only
      })

    caller
  end

  # The head's presses by key, in the order the page draws them.
  defp head_presses(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid^=hub-mcp-head-]")
    |> LazyHTML.attribute("data-testid")
    |> Enum.map(&String.replace_prefix(&1, "hub-mcp-head-", ""))
  end

  # The name and the address the People tab shows for `person`.
  defp listed(view, person) do
    row =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=hub-mcp-person][data-user='#{person.id}']")

    text = &(row |> LazyHTML.query("[data-testid=#{&1}]") |> LazyHTML.text() |> String.trim())
    {text.("hub-mcp-person-name"), text.("hub-mcp-person-address")}
  end

  # How many live keys the People tab says `person` has.
  defp keys_of(view, person) do
    [keys] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(
        "[data-testid=hub-mcp-person][data-user='#{person.id}'] [data-testid=hub-mcp-person-keys]"
      )
      |> LazyHTML.attribute("data-keys")

    keys
  end

  # The number of the page's "Keys and sign-ins" tile.
  defp live_keys(view) do
    [number] =
      Regex.run(
        ~r/\d+/,
        view
        |> element("[data-testid=hub-mcp-number-keys]")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
      )

    number
  end

  # The full-list budget for one test: the CMS's derived tools put `dev` over the window, so a
  # test of a list in its budget sets one it fits in.
  defp budget(tokens) do
    before = Application.get_env(:mishka_automation, :hub_full_budget)
    Application.put_env(:mishka_automation, :hub_full_budget, tokens)

    on_exit(fn ->
      if before,
        do: Application.put_env(:mishka_automation, :hub_full_budget, before),
        else: Application.delete_env(:mishka_automation, :hub_full_budget)
    end)
  end

  describe "a built-in MCP" do
    test "opens read only, with its tools and how to connect, for a master and a site admin",
         ctx do
      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_hub(conn, :mcp, "read")

        assert has_element?(view, "h1", "Read only")

        assert has_element?(
                 view,
                 "[data-testid=hub-mcp-banner][data-tone=built_in]",
                 "This MCP is built in"
               )

        assert has_element?(view, "[data-testid=hub-mcp-tool]")
        assert has_element?(view, "[data-testid=hub-mcp-head-copy]")
        assert has_element?(view, "[data-testid=hub-mcp-head-new_key]")

        for press <- ~w(edit pause remove) do
          refute has_element?(view, "[data-testid=hub-mcp-head-#{press}]")
        end
      end
    end

    test "a tool of a group listed in full says the name a client lists it by; a searched one, or a full one over its budget, does not",
         ctx do
      budget(1_000_000)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "dev")

      [first | _rest] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=hub-mcp-tool]")
        |> LazyHTML.attribute("data-tool")

      wire = Full.wire_name(first)

      assert has_element?(
               view,
               "[data-testid=hub-mcp-tool][data-tool='#{first}'] [data-testid=hub-tool-wire][data-wire='#{wire}']"
             )

      assert view
             |> element("[data-testid=hub-tool-wire][data-wire='#{wire}']")
             |> render()
             |> unmarked() =~
               "in your client: #{wire}"

      budget(1)

      for searched <- ["all", "read"] do
        {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, searched)
        assert has_element?(view, "[data-testid=hub-mcp-tool]")
        refute has_element?(view, "[data-testid=hub-tool-wire]")
      end
    end

    test "an unknown key and another site's MCP read as not here", ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      Hub.hub_mcp!(
        key: "far",
        tools: [@tool],
        site_id: other.id,
        actor: ctx.master,
        tenant: other.id
      )

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "nothing_here")
      assert has_element?(view, "[data-testid=hub-mcp-not-here]")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "far")
      assert has_element?(view, "[data-testid=hub-mcp-not-here]")

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "far", site: other.id)
      refute has_element?(view, "[data-testid=hub-mcp-not-here]")
      assert has_element?(view, "[data-testid=hub-mcp-site]")
    end

    test "a tab's address names the site once, so Connect and Keys open on a master's site",
         ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      Hub.hub_mcp!(
        key: "far",
        tools: [@tool],
        site_id: other.id,
        actor: ctx.master,
        tenant: other.id
      )

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "far", site: other.id)

      hrefs =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("a[href*='/hub/mcps/far']")
        |> LazyHTML.attribute("href")

      assert hrefs != []

      for href <- hrefs do
        %URI{query: query} = URI.parse(href)
        assert URI.decode_query(query)["site"] == other.id
        assert [_before, _after] = String.split(href, "site=")
      end

      view |> element("a[href*='tab=connect']") |> render_click()
      assert has_element?(view, "[data-testid=hub-mcp-connect-row]")
    end
  end

  describe "a made MCP" do
    test "its page counts its tools, keys and calls, and lists its tools", ctx do
      mcp = mcp!(ctx, [])
      hub_key!(ctx, name: "on-shop", group: mcp.key)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp)

      assert has_element?(view, "h1", "Shop helper")
      assert has_element?(view, "[data-testid=hub-mcp-number-tools]", "1")
      assert has_element?(view, "[data-testid=hub-mcp-number-keys]", "1")

      assert has_element?(
               view,
               "[data-testid=hub-mcp-tool][data-tool='#{@tool}'][data-here=true]"
             )

      assert has_element?(view, "[data-testid=hub-mcp-state][data-state=on]")
    end

    test "a tool the site turns off or sets to Never while the page is open says so at once",
         ctx do
      mcp = mcp!(ctx, [])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp)
      cap = "[data-testid=hub-mcp-tool][data-tool='#{@tool}'] [data-testid=hub-mcp-tool-policy]"
      refute has_element?(view, cap <> "[data-cap=off]")

      admin = person!(ctx, ["admin:dashboard:automation:*"])
      {:ok, _} = StandIns.set_tool(admin, ctx.site.id, tool(), false)
      settled(view)
      assert has_element?(view, cap <> "[data-cap=off]")

      {:ok, _} = StandIns.set_tool(admin, ctx.site.id, tool(), nil)

      {:ok, _} =
        StandIns.set_tool_policy(admin, ctx.site.id, tool(), :never)

      settled(view)
      assert has_element?(view, cap <> "[data-cap=never]")
    end

    test "a tool that runs alone but for some records says which", ctx do
      :ok =
        plug_in(MishkaCmsCore.Agent.Actions.event(), MishkaAutomation.Test.Hooks.HubLedgerActions)

      tool = "hub_ledger:entry:update"
      mcp = mcp!(ctx, tools: [tool], reads_only: false)

      line =
        "[data-testid=hub-mcp-tool][data-tool='#{tool}'] [data-testid=hub-mcp-tool-asks-when]"

      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        {:ok, view, _html} = open_hub(conn, :mcp, mcp)
        said = view |> element(line) |> render() |> unmarked()
        assert said =~ "Asks first for one that is final"
      end
    end

    test "Edit changes its name and tools, never its address", ctx do
      mcp = mcp!(ctx, [])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp)

      view |> element("[data-testid=hub-mcp-head-edit]") |> render_click()
      render_async(view)
      refute has_element?(view, "[id^=hub-mcp-form] input[name='form[key]']")

      view
      |> form("[id^=hub-mcp-form] form")
      |> render_submit(%{"form" => %{"name" => "Orders helper"}})

      assert has_element?(view, "h1", "Orders helper")

      assert %HubMcp{key: "shop", name: "Orders helper"} =
               Ash.get!(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false)
    end

    test "Pause shows the paused banner and Resume, and Archive goes back to the hub", ctx do
      mcp = mcp!(ctx, [])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp)
      assert view |> head_presses() |> List.last() == "remove"

      view |> element("[data-testid=hub-mcp-head-pause]") |> render_click()
      assert view |> head_presses() |> List.last() == "remove"
      assert has_element?(view, "[data-testid=hub-mcp-state][data-state=paused]")
      assert has_element?(view, "[data-testid=hub-mcp-head-resume]", "Resume")
      assert has_element?(view, "[data-testid=hub-mcp-banner][data-tone=paused]", "Resumed")
      refute render(view) =~ "Turn"

      assert has_element?(view, "[data-testid=hub-mcp-head-remove]", "Archive")
      refute has_element?(view, "[data-testid=hub-mcp-head-remove]", "Remove")
      view |> element("[data-testid=hub-mcp-head-remove]") |> render_click()
      render_submit(view, "question_confirm", %{"reason" => "Not needed"})
      {to, _flash} = assert_redirect(view)
      assert to =~ "/automation/hub"
      assert {:error, _gone} = Ash.get(HubMcp, mcp.id, tenant: ctx.site.id, authorize?: false)
    end

    test "What I get: a person who may not use it gets nothing, one who may gets the tool", ctx do
      mcp = mcp!(ctx, access: :people)
      listed = person!(ctx)
      Hub.hub_mcp_person!(mcp, listed, actor: ctx.site_admin)
      hub_key!(ctx, name: "listed-key", group: mcp.key, user_id: listed.id)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp)
      assert has_element?(view, "[data-testid=hub-mcp-gets-person][data-user='#{listed.id}']")

      view
      |> element("[data-testid=hub-mcp-gets-person][data-user='#{listed.id}']")
      |> render_click()

      render_async(view)
      assert has_element?(view, "[data-testid=hub-mcp-got][data-tool='#{@tool}']")
    end
  end

  describe "its people" do
    test "Add people lists this site's people only and puts one on the list; Take off has Undo",
         ctx do
      mcp = mcp!(ctx, access: :people)
      here = person!(ctx)
      other = create_site!()

      far =
        create_user_with_permissions!(["admin:dashboard:automation:hub:keys"], site_id: other.id)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "people")
      assert has_element?(view, "[data-testid=hub-mcp-people-empty]")

      view |> element("[data-testid=hub-mcp-people-add]") |> render_click()
      render_async(view)

      picker = "[id^=search-select-hub-mcp-person-form][id$=-user_id]"

      search =
        &render_hook(element(view, picker), "relation_search", %{
          "filter" => "user_id",
          "value" => &1
        })

      search.(to_string(far.email))
      refute has_element?(view, picker, MishkaAutomation.People.display(far.email))
      search.(to_string(here.email))
      assert has_element?(view, picker, MishkaAutomation.People.display(here.email))
      refute has_element?(view, picker <> " [role=option]", "@")

      view
      |> element(picker)
      |> render_hook("relation_select", %{
        "filter" => "user_id",
        "id" => here.id,
        "label" => to_string(here.email)
      })

      view |> form("[id^=hub-mcp-person-form] form") |> render_submit(%{})
      render_async(view)

      assert [%HubMcpPerson{user_id: user_id}] =
               Ash.read!(HubMcpPerson, tenant: ctx.site.id, authorize?: false)

      assert user_id == here.id
      assert has_element?(view, "[data-testid=hub-mcp-person]")

      view |> element("[data-testid=hub-mcp-person-off]") |> render_click()
      view |> form("[id^=hub-take-off-form] form") |> render_submit(%{})
      render_async(view)
      assert Ash.read!(HubMcpPerson, tenant: ctx.site.id, authorize?: false) == []

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      # Undo is a message the toast sends to the page; the next render follows it.
      render(view)
      assert [%HubMcpPerson{}] = Ash.read!(HubMcpPerson, tenant: ctx.site.id, authorize?: false)
    end

    test "a person put on or taken off in another tab is drawn without a reload", ctx do
      mcp = mcp!(ctx, access: :people)
      here = person!(ctx)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "people")

      listed =
        settled(view, fn -> Hub.hub_mcp_person!(mcp, here, actor: ctx.site_admin) end)

      assert has_element?(view, "[data-testid=hub-mcp-person]")

      settled(view, fn ->
        Ash.destroy!(listed, action: :remove, actor: ctx.site_admin, tenant: ctx.site.id)
      end)

      refute has_element?(view, "[data-testid=hub-mcp-person]")
    end

    test "a key made, used or revoked for a listed person moves their row without a reload",
         ctx do
      mcp = mcp!(ctx, access: :people)
      [here, other] = [person!(ctx), person!(ctx)]
      for person <- [here, other], do: Hub.hub_mcp_person!(mcp, person, actor: ctx.site_admin)

      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        {:ok, view, _html} = open_hub(conn, :mcp, mcp, tab: "people")
        assert keys_of(view, here) == "0"

        key =
          settled(view, fn -> hub_key!(ctx, name: "theirs", group: "shop", user_id: here.id) end)

        assert keys_of(view, here) == "1"
        assert keys_of(view, other) == "0"

        settled(view, fn ->
          Ash.update!(key, %{why: "Not needed"},
            action: :revoke,
            actor: ctx.site_admin,
            tenant: ctx.site.id
          )
        end)

        assert keys_of(view, here) == "0"
      end
    end

    test "a site admin without the user area reads who is on the list, their own row included",
         ctx do
      mcp = mcp!(ctx, access: :people)
      here = person!(ctx)

      for person <- [here, ctx.site_admin],
          do: Hub.hub_mcp_person!(mcp, person, actor: ctx.site_admin)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "people")

      for person <- [here, ctx.site_admin] do
        assert listed(view, person) == {People.display(person.email), to_string(person.email)}
      end
    end

    test "a master on the list is \"A master\" to a site admin, by name to a master", ctx do
      mcp = mcp!(ctx, access: :people)

      Ash.Seed.seed!(HubMcpPerson, %{mcp_id: mcp.id, user_id: ctx.master.id, site_id: ctx.site.id})

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "people")
      assert listed(view, ctx.master) == {"A master", ""}

      {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, mcp, tab: "people")

      assert listed(view, ctx.master) ==
               {People.display(ctx.master.email), to_string(ctx.master.email)}
    end

    test "an MCP for staff shows who uses it instead of a list", ctx do
      mcp = mcp!(ctx, [])
      hub_key!(ctx, name: "on-shop", group: mcp.key)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "people")
      refute has_element?(view, "[data-testid=hub-mcp-people-add]")
      render_async(view)
      assert has_element?(view, "[data-testid=hub-mcp-user]")
    end
  end

  describe "its keys and calls" do
    test "a key of a person taken off the list says so and is not counted as live, until they are back",
         ctx do
      mcp = mcp!(ctx, access: :people)
      person = person!(ctx)
      listed = Hub.hub_mcp_person!(mcp, person, actor: ctx.site_admin)
      key = hub_key!(ctx, name: "theirs", group: "shop", user_id: person.id)
      hub_key!(ctx, name: "of-a-master", group: "shop", actor: ctx.master)

      row = "[data-testid=hub-client-row][href$='#{key.id}'][data-state=off_list]"

      Enum.reduce([ctx.site_admin_conn, ctx.master_conn], listed, fn conn, listed ->
        {:ok, view, _html} = open_hub(conn, :mcp, mcp, tab: "keys")
        refute has_element?(view, "[data-testid=hub-client-off-list]")
        assert live_keys(view) == "2"

        settled(view, fn ->
          Ash.destroy!(listed, action: :remove, actor: ctx.site_admin, tenant: ctx.site.id)
        end)

        assert has_element?(view, row, words("Not on the list any more: it can't call this MCP"))
        assert live_keys(view) == "1"

        {:ok, reopened, _html} = open_hub(conn, :mcp, mcp, tab: "keys")
        assert has_element?(reopened, row)
        assert live_keys(reopened) == "1"

        again =
          settled(view, fn -> Hub.hub_mcp_person!(mcp, person, actor: ctx.site_admin) end)

        refute has_element?(view, "[data-testid=hub-client-off-list]")
        assert live_keys(view) == "2"
        again
      end)
    end

    test "New key here makes a key on this MCP, shown once with each agent's setup", ctx do
      mcp = mcp!(ctx, [])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "keys")

      view |> element("[data-testid=hub-mcp-new-key]") |> render_click()
      render_async(view)

      view
      |> form("[id^=hub-key-form] form")
      |> render_submit(%{"form" => %{"name" => "shop-ci", "calls_a_minute" => "60"}})

      render_async(view)
      assert has_element?(view, "[data-testid=hub-key-token]")

      assert has_element?(
               view,
               "#hub-key-drawer [data-testid=hub-connect-text]",
               "/mcp/shop"
             )

      # What is copied into a terminal never holds the key itself.
      drawer = view |> element("#hub-key-drawer") |> render() |> LazyHTML.from_fragment()
      key = drawer |> LazyHTML.query("[data-testid=hub-key-token]") |> LazyHTML.text()
      lines = drawer |> LazyHTML.query("[data-testid=hub-connect-text]") |> LazyHTML.text()
      assert String.trim(key) != ""
      refute lines =~ String.trim(key)
      assert lines =~ "read -rs MISHKA_MCP_KEY"

      assert %HubClient{group: "shop"} =
               Ash.read_one!(HubClient |> Ash.Query.filter(name == "shop-ci"),
                 tenant: ctx.site.id,
                 authorize?: false
               )

      view |> element("[data-testid=hub-key-done]") |> render_click()
      refute has_element?(view, "[data-testid=hub-key-token]")
    end

    test "Calls lists this MCP's calls only", ctx do
      mcp = mcp!(ctx, [])
      key = hub_key!(ctx, name: "on-shop", group: mcp.key)
      Call.run(caller(key, ctx.site_admin), "nothing:here:at_all", %{})
      Call.run(caller(ctx.key, ctx.site_admin), "elsewhere:tool:read", %{})

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "calls")
      assert has_element?(view, "[data-testid=hub-call-row]", "nothing:here:at_all")
      refute has_element?(view, "[data-testid=hub-call-row]", "elsewhere:tool:read")

      settled(view, fn ->
        Call.run(caller(ctx.key, ctx.site_admin), "elsewhere:tool:later", %{})
        Call.run(caller(key, ctx.site_admin), "nothing:here:later", %{})
      end)

      assert has_element?(view, "[data-testid=hub-call-row]", "nothing:here:later")
      refute has_element?(view, "[data-testid=hub-call-row]", "elsewhere:tool:later")
    end

    test "Connect shows this MCP's address and its setup for the chosen agent", ctx do
      mcp = mcp!(ctx, [])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "connect")

      assert has_element?(
               view,
               "[data-testid=hub-mcp-connect-row]",
               hub_address(ctx.site, "shop")
             )

      assert has_element?(
               view,
               "[data-testid=hub-connect-text]",
               "claude mcp add --transport http #{MishkaAutomation.Hub.Connect.client_name(ctx.site.id, "shop")} #{hub_address(ctx.site, "shop")}"
             )

      view |> element("[data-testid=hub-connect-agent-cursor]") |> render_click()
      assert has_element?(view, "[data-testid=hub-connect][data-agent=cursor]")
    end
  end

  describe "the agent tabs" do
    test "the agents are a tab list, the shown one selected, with the line saying any client may connect",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "read", tab: "connect")
      doc = view |> render() |> LazyHTML.from_fragment()

      [list] =
        doc
        |> LazyHTML.query(~s([data-testid=hub-connect] [role=tablist][aria-label="Your agent"]))
        |> Enum.to_list()

      assert LazyHTML.attribute(list, "role") == ["tablist"]

      tabs =
        doc |> LazyHTML.query("[data-testid^=hub-connect-agent-][role=tab]") |> Enum.to_list()

      assert [_, _, _, _, _] = tabs

      selected = for tab <- tabs, LazyHTML.attribute(tab, "aria-selected") == ["true"], do: tab
      assert [one] = selected
      assert LazyHTML.attribute(one, "tabindex") == ["0"]
      assert LazyHTML.attribute(one, "data-testid") == ["hub-connect-agent-claude_code"]

      for tab <- tabs -- selected, do: assert(LazyHTML.attribute(tab, "tabindex") == ["-1"])

      assert has_element?(
               view,
               "[data-testid=hub-connect-any-client]",
               "Any MCP client may connect"
             )

      refute has_element?(view, "[role=radiogroup]")
      refute has_element?(view, "[role=radio]")
    end

    test "the way in is a switch labelled Show setup for, and a press changes only the lines",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "read", tab: "connect")

      assert has_element?(view, ~s([role=group][aria-label="Show setup for"]))
      assert has_element?(view, "[data-testid=hub-connect-way-browser][aria-pressed=true]")

      view |> element("[data-testid=hub-connect-way-key]") |> render_click()

      assert has_element?(view, "[data-testid=hub-connect-way-key][aria-pressed=true]")
      assert has_element?(view, "[data-testid=hub-connect][data-way=key]")
    end

    test "the arrow keys move the shown agent and wrap, and the new tab takes the focus", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "read", tab: "connect")
      selected = "[data-testid=hub-connect-agent-claude_code][aria-selected=true]"

      assert has_element?(view, selected)
      refute has_element?(view, "[phx-mounted]")

      view |> element(selected) |> render_keydown(%{"key" => "ArrowRight"})
      assert has_element?(view, "[data-testid=hub-connect][data-agent=codex]")

      assert has_element?(
               view,
               "[data-testid=hub-connect-agent-codex][aria-selected=true][phx-mounted]"
             )

      view
      |> element("[data-testid=hub-connect-agent-codex][aria-selected=true]")
      |> render_keydown(%{"key" => "ArrowLeft"})

      view
      |> element("[data-testid=hub-connect-agent-claude_code][aria-selected=true]")
      |> render_keydown(%{"key" => "ArrowLeft"})

      assert has_element?(view, "[data-testid=hub-connect][data-agent=any]")

      view
      |> element("[data-testid=hub-connect-agent-any][aria-selected=true]")
      |> render_keydown(%{"key" => "a"})

      assert has_element?(view, "[data-testid=hub-connect][data-agent=any]")
    end

    test "a press with the mouse moves no focus", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "read", tab: "connect")

      view
      |> element("[data-testid=hub-connect-agent-claude_code][aria-selected=true]")
      |> render_keydown(%{"key" => "ArrowRight"})

      view |> element("[data-testid=hub-connect-agent-cursor]") |> render_click()
      assert has_element?(view, "[data-testid=hub-connect-agent-cursor][aria-selected=true]")
      refute has_element?(view, "[phx-mounted]")
    end
  end

  describe "Connect and Calls" do
    test "with no known address it reads Pick a site, with nothing to copy; on a site the address",
         ctx do
      {:ok, record} = McpPage.read(ctx.master, "read")

      html =
        render_component(&McpTabs.connect/1,
          record: record,
          context: %{actor: ctx.master, site_id: nil, record: record, origin: ""}
        )

      row =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s([data-testid=hub-mcp-connect-row][data-row=address]))

      assert LazyHTML.attribute(row, "data-known") == ["false"]
      assert LazyHTML.text(row) =~ "Pick a site to see its address"
      refute html =~ "hub-mcp-connect-copy"
      refute html =~ "/mcp/read"

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "read", tab: "connect")

      assert has_element?(
               view,
               ~s([data-testid=hub-mcp-connect-row][data-row=address][data-known=true]),
               hub_address(ctx.site, "read")
             )

      assert has_element?(view, "[data-testid=hub-mcp-connect-copy]")
    end

    test "Calls says how many days the log keeps, as the log keeps them", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "read", tab: "calls")

      assert MishkaCmsCore.Test.Text.unmarked(render(view)) =~
               "The log keeps #{MishkaAutomation.HubCall.keep_days()} days."
    end
  end
end
