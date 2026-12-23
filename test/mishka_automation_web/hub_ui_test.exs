# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubUiTest do
  @moduledoc """
  The structure of the hub pages' look (design boards Hub and MCP): the Connect card is one compact
  box that keeps its size for every agent and way, a dark block stays dark in the CMS dark theme,
  the MCP cards never leave a lone card on a row, the New MCP window has one scroll area and
  shows the address as it is typed, and the MCP pages say "Built in" once.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.{Call, Caller}
  alias MishkaAutomation.Test.Hub

  @dark_theme "[data-theme=dark]_&]:[filter:invert(1)_contrast(1.19)_hue-rotate(180deg)]"

  defp classes(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&LazyHTML.attribute(&1, "class"))
    |> List.flatten()
    |> Enum.join(" ")
  end

  describe "the hub's Connect card" do
    test "is one box, the same for every agent and way, with the notes folded", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      for agent <- ~w(claude_code codex opencode cursor any), way <- ~w(browser key) do
        view |> element("[data-testid=hub-connect-agent-#{agent}]") |> render_click()
        view |> element("[data-testid=hub-connect-way-#{way}]") |> render_click()

        html = view |> element("[data-testid=hub-connect]") |> render()
        doc = LazyHTML.from_fragment(html)

        assert length(Enum.to_list(LazyHTML.query(doc, "[data-testid=hub-connect-box]"))) == 1
        assert classes(view, "[data-testid=hub-connect-box]") =~ "sm:h-[17rem]"
        assert has_element?(view, "[data-testid=hub-connect-way-key]")

        for note <- LazyHTML.query(doc, "[data-note=true]") do
          assert [_details] = LazyHTML.query(doc, "details [data-note=true]") |> Enum.to_list()
          assert LazyHTML.attribute(note, "data-note") == ["true"]
        end
      end
    end

    test "a Copy button copies, says Copied on itself for a moment and keeps the page's toast",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      doc = view |> element("[data-testid=hub-connect]") |> render() |> LazyHTML.from_fragment()
      [button | _rest] = doc |> LazyHTML.query("[data-testid=hub-connect-copy]") |> Enum.to_list()
      [click] = LazyHTML.attribute(button, "phx-click")

      assert click =~ "mishka:copy"
      assert click =~ "mishka_copied"
      assert click =~ "mk-copied"

      # What it copies is the text drawn beside it.
      [shown | _rest] = doc |> LazyHTML.query("[data-testid=hub-connect-text]") |> Enum.to_list()
      assert click =~ shown |> LazyHTML.text() |> String.trim() |> JSON.encode!()

      assert [copied] =
               button |> LazyHTML.query("[data-testid=hub-connect-copied]") |> Enum.to_list()

      assert LazyHTML.text(copied) =~ "Copied"
      assert LazyHTML.attribute(copied, "class") |> hd() =~ "group-[.mk-copied]:inline"
    end

    test "says that coding agents come later, from the address card and from what an agent may do",
         ctx do
      for conn <- [ctx.site_admin_conn, ctx.master_conn],
          press <- ["hub-connect-more", "hub-workflows-coding"] do
        {:ok, view, _html} = open_hub(conn)
        refute render(view) =~ "Coding agents come in a later version"

        view |> element("[data-testid=#{press}]") |> render_click()
        assert render(view) =~ "Coding agents come in a later version"
      end
    end

    test "names every agent's setup the same way", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      for agent <- ~w(claude_code codex opencode) do
        view |> element("[data-testid=hub-connect-agent-#{agent}]") |> render_click()
        text = view |> element("[data-testid=hub-connect]") |> render()
        assert text =~ "mishka-all"
        refute text =~ "mishka_all"
      end
    end

    test "the address row holds the pill and Copy, and the address breaks only at a slash",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert has_element?(view, "[data-testid=hub-address-url] wbr")
      assert has_element?(view, "[data-testid=hub-address-copy]")
      refute classes(view, "[data-testid=hub-address-url]") =~ "overflow-wrap:anywhere"
    end
  end

  describe "the dark blocks" do
    test "the address card, the call log and a code box carry the dark theme's filter", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      for testid <- ~w(hub-address hub-calls) do
        assert classes(view, "[data-testid=#{testid}]") =~ @dark_theme
      end

      mcp =
        Hub.hub_mcp!(
          key: "shop",
          tools: ["workflows.read"],
          actor: ctx.site_admin,
          tenant: ctx.site.id
        )

      {:ok, calls, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "calls")
      assert classes(calls, "[data-testid=hub-mcp-calls-tab]") =~ @dark_theme

      {:ok, connect, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "connect")
      assert classes(connect, "[data-testid=hub-connect-text]") =~ @dark_theme
    end

    test "the shared helper is one class string for every dark block" do
      assert MishkaAutomationWeb.Components.dark_block_class() =~ "bg-[#17161a]"
      assert MishkaAutomationWeb.Components.dark_block_class() =~ @dark_theme
    end
  end

  describe "the hub page's layout" do
    test "the MCP cards fill the row, the page is a positioned root and a row of cards shares one height",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert classes(view, "[data-testid=hub-groups]") =~ "auto-fit"
      refute classes(view, "[data-testid=hub-groups]") =~ "grid-cols-5"
      assert classes(view, "[data-testid=automation-hub-page]") =~ "relative"
      assert render(view) =~ "items-stretch gap-4"
    end

    test "a call line wraps instead of cutting the reason of a refusal", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      refute classes(view, "[data-testid=hub-call-line]") =~ "truncate"
    end
  end

  describe "the New MCP window" do
    test "has no inner scroll area, ten rows a page, two lines of description and a live address",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> element("[data-testid=hub-mcp-new]") |> render_click()
      render_async(view)

      refute render(view) =~ "max-h-[340px]"

      rows =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=tools-pick-row]")

      assert length(Enum.to_list(rows)) == 10
      assert classes(view, "[data-testid=tools-pick-row] .line-clamp-2") =~ "line-clamp-2"
      assert has_element?(view, "[data-testid=tools-pick-row][title]")

      view
      |> form("[id^=hub-mcp-form] form")
      |> render_change(%{"form" => %{"key" => "shop"}})

      assert render(view) =~ "/mcp/shop"
    end

    test "the New MCP button shows that it is working", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      assert classes(view, "[data-testid=hub-mcp-new]") =~ "phx-click-loading:opacity-60"
    end
  end

  describe "the phone's tap sizes (below sm, 44px: min-h-11 or h-11)" do
    @phone "max-[640px]:"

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

    defp tall_on_phone?(view, selector) do
      classes = classes(view, selector)
      classes != "" and (classes =~ @phone <> "h-11" or classes =~ @phone <> "min-h-11")
    end

    test "the hub's head buttons, the Live button and New MCP are 44px tall on a phone", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      for testid <-
            ~w(hub-head-automation.hub.new_key hub-head-automation.hub.add_server hub-head-automation.hub.new_mcp hub-mcp-new) do
        assert tall_on_phone?(view, "[data-testid='#{testid}']"), "#{testid} is short on a phone"
      end

      assert classes(view, "span#page-live") =~ @phone <> "[&_button]:h-11"
    end

    test "the Clients tabs and See all N clients are 44px tall on a phone", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :hub, nil, clients: "all")

      for tab <- ~w(connected all) do
        selector = "[data-testid=hub-clients-view-#{tab}]"
        assert tall_on_phone?(view, selector), "the #{tab} tab is short on a phone"
      end

      assert tall_on_phone?(view, "[data-testid=hub-clients-all]")
    end

    test "the New MCP window's section chips and source chips are 44px tall on a phone", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> element("[data-testid=hub-mcp-new]") |> render_click()
      render_async(view)

      for testid <- ~w(sections-pick-chip tools-pick-source) do
        assert tall_on_phone?(view, "[data-testid=#{testid}]"), "#{testid} is short on a phone"
      end
    end

    test "a call-log row is 44px tall on a phone", ctx do
      Call.run(caller(ctx.key, ctx.site_admin), "nothing:here:at_all", %{})
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      render_async(view)

      assert has_element?(view, "[data-testid=hub-call-row]", "nothing:here:at_all")
      assert tall_on_phone?(view, "[data-testid=hub-call-row]")
    end
  end

  describe "an MCP page" do
    test "says Built in once, and a made MCP's tool lines keep two lines of description", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "read")

      html = render(view)
      assert length(Regex.scan(~r/>\s*Built in\s*</, html)) == 1
      assert classes(view, "[data-testid=hub-mcp-tool] .line-clamp-2") =~ "line-clamp-2"
    end
  end
end
