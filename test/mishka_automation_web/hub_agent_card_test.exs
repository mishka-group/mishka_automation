# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubAgentCardTest do
  @moduledoc """
  The hub card "What an agent may do" as a person reads it: each source is its extension's short
  name, the first sources show and "+N" opens the rest; each list shows its first rows with Show
  more and Show less, never a list that scrolls inside the card; a person's line is a short
  sentence, never an action's description for a developer. And the MCP cards: one hover target,
  one sentence for what a list costs, one footer shape.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomationWeb.Hub.Sections

  describe "the sources" do
    test "are the extensions' short names, never their package descriptions", ctx do
      {:ok, view, html} = open_hub(ctx.site_admin_conn)

      assert has_element?(
               view,
               "[data-testid=hub-agent-source][data-source=mishka_automation]",
               "Automation"
             )

      assert has_element?(
               view,
               "[data-testid=hub-agent-source][data-source=mishka_cms_core]",
               "Mishka CMS"
             )

      refute html =~ "as an extension"
      refute html =~ "multi-tenant runtime"
    end

    test "a label comes from the extension's own name, the core's tools are Mishka CMS" do
      assert Agent.label("mishka_automation") == "Automation"
      assert Agent.label("mishka_cms_core") == "Mishka CMS"
      assert Agent.label("crm") == "crm"

      assert %{"mishka_automation" => "Automation", "crm" => "crm"} =
               Agent.labels(["mishka_automation", "crm"])
    end

    test "the first four show; +N opens the rest in the browser and Show less closes them",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      sources = view |> render() |> count("data-testid=\"hub-agent-source\"")

      if sources > 5 do
        assert has_element?(view, "#hub-agent-sources-rest.hidden")
        more = element(view, "[data-testid=hub-agent-sources-more]")
        assert render(more) =~ "+#{sources - 5}"
        assert render(more) =~ "#hub-agent-sources-rest"
        assert has_element?(view, "#hub-agent-sources-rest [data-testid=hub-agent-sources-less]")
      else
        refute has_element?(view, "[data-testid=hub-agent-sources-more]")
      end
    end

    test "+N and Show less are mirrored: the rest's hidden class and the +N chip's hide and show" do
      ops = fn js ->
        Enum.map(js.ops, fn [op, args] -> {op, args.to, Map.get(args, :names)} end)
      end

      assert ops.(MishkaAutomationWeb.Hub.Sections.sources_more()) == [
               {"remove_class", "#hub-agent-sources-rest", ["hidden"]},
               {"hide", "#hub-agent-sources-plus", nil}
             ]

      assert ops.(MishkaAutomationWeb.Hub.Sections.sources_less()) == [
               {"add_class", "#hub-agent-sources-rest", ["hidden"]},
               {"show", "#hub-agent-sources-plus", nil}
             ]
    end

    test "a source picks the tools of the two lists and is marked as pressed", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view
      |> element("[data-testid=hub-agent-source][data-source=mishka_automation]")
      |> render_click()

      assert has_element?(
               view,
               "[data-testid=hub-agent-source][data-source=mishka_automation][aria-pressed=true]"
             )

      html = show_all(view, "see")
      sources = Regex.scan(~r/data-testid="hub-workflow-tool" data-source="([^"]+)"/, html)
      assert sources != []
      assert Enum.all?(sources, fn [_all, source] -> source == "mishka_automation" end)
    end
  end

  describe "the lists" do
    test "show their first rows, Show more adds rows, Show less goes back; none scrolls", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      refute view |> element("[data-testid=hub-workflows]") |> render() =~ "overflow-y-auto"

      box = "[data-testid=hub-agent-shown][data-box=see]"
      first = Sections.first_rows()
      assert has_element?(view, box <> "[data-shown='#{first}']")
      assert visible_tools(view, "see") == first

      view |> element(box <> " [data-testid=hub-agent-more]") |> render_click()
      assert visible_tools(view, "see") == first + Sections.more_rows()
      assert has_element?(view, box <> " [data-testid=hub-agent-less]")

      view |> element(box <> " [data-testid=hub-agent-less]") |> render_click()
      assert visible_tools(view, "see") == first
      refute has_element?(view, box <> " [data-testid=hub-agent-less]")
    end

    test "Only a person shows short lines, never a developer's description", ctx do
      {:ok, view, _html} = open_hub(ctx.master_conn)
      show_all(view, "person")
      html = view |> element("[data-testid=hub-workflows-person]") |> render()

      lines =
        Regex.scan(~r/data-testid="hub-only-person-line"[^>]*>\s*<span[^>]*>\s*([^<]+)</, html)

      assert lines != []
      refute html =~ "via MishkaGervaz"
      refute html =~ "(master users only)"
    end

    test "a short line is the first clause of a summary, without a developer's notes" do
      assert Agent.short_line("Updates a user via MishkaGervaz form (master users only)") ==
               "Updates a user"

      assert Agent.short_line("Gives a key a new key; the old one stops at once.") ==
               "Gives a key a new key"

      assert Agent.short_line(
               "Makes an access key on the person's own site, read only unless staff let it change things"
             ) == "Makes an access key on the person's own site"

      assert Agent.short_line("Deletes it, its versions and its runs: at once when it never ran") ==
               "Deletes it, its versions and its runs"

      assert Agent.short_line(nil) == nil
    end
  end

  describe "the MCP cards" do
    test "each card is one hover target and says in one word how its tools are sent", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      card = "[data-testid=hub-group-all]"

      assert has_element?(view, card <> ".mk-card")
      refute has_element?(view, card <> " [data-testid=hub-group-open].mk-card")

      assert has_element?(
               view,
               card <> " [data-testid=hub-group-mode][data-mode=search]",
               "Search"
             )

      refute render(view) =~ "-token window"
    end

    test "the tool count of a card is counted from the catalogue", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      counted = length(MishkaAutomation.Hub.Catalog.site_tools(ctx.site.id, ctx.site_admin))

      assert has_element?(
               view,
               "[data-testid=hub-group-all] [data-testid=hub-group-tools][data-count='#{counted}']"
             )
    end

    test "a card that stays on says why in its note line, with no button", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert has_element?(view, "[data-testid=hub-group-stays-on]", "new keys start on it")
      refute has_element?(view, "[data-testid=hub-group-read] [data-testid=hub-group-turn-off]")
      assert has_element?(view, "[data-testid=hub-group-built-in-note]", "never deleted")
    end

    test "Add a rule draws its plus as the button's icon, on one line", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      button = view |> element("[data-testid=hub-rule-add]") |> render()
      assert button =~ "whitespace-nowrap"
      [_before, label] = String.split(button, "</svg>", parts: 2)
      assert label =~ ~r/^\s*<span>\s*Add a rule\s*<\/span>/
    end
  end

  defp visible_tools(view, box) do
    view
    |> element("[data-testid=hub-workflows-#{box}]")
    |> render()
    |> count("data-testid=\"hub-workflow-tool\"")
  end

  defp count(html, needle), do: html |> String.split(needle) |> length() |> Kernel.-(1)
end
