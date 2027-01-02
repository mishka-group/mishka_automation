# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.LibraryPageTest do
  @moduledoc """
  The Library (#35): every step type the plugins bring on its family's shelf, with how many
  workflows of the site hold it and the keys no plugin brings; every tool the extensions declare,
  found by words, default and source, ten to a page; what a tool may do alone set for the site
  after asking, with Undo, a locked tool kept with a person and a person without the settings area
  refused. A site admin reads their site, a master their picked site, or every site on All sites
  where a choice is the default of every site. How much a tool is used is read from the steps that
  call it. What needs AI says it is a sample.
  """
  # serve_localhost!/1 caches the master site for the whole node; the test's tools are a plugin on
  # a global event.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  import ExUnit.CaptureLog

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Library.{Anatomy, Parts}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Library.Index
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @path "/admin/dashboard/automation/library"
  @create "automation_test:project:create"
  @destroy "automation_test:project:destroy"
  @locked "runtime:redirect:permanent_destroy"

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    Installer.register!(MishkaAutomation.Test.Hooks.Tools, Operation.event())

    # A master on All sites keeps the default of every site, which the settings cache holds
    # outside the test's transaction.
    on_exit(fn ->
      for key <- ~w(automation.tools.policy automation.tools.off),
          do: MishkaCmsCore.Runtime.States.SettingsState.delete(nil, key)
    end)

    opts = [actor: admin, tenant: site.id]
    create_workflow!(%{project_id: project.id, draft: draft("Weekly digest", ["http"])}, opts)
    %{opts: opts, site_conn: log_in(build_conn_for_host(), admin)}
  end

  defp draft(name, types) do
    %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" =>
        for {type, n} <- Enum.with_index(types) do
          %{"id" => "s#{n}", "group" => "main", "type" => type, "name" => "Step #{n}"}
        end
    }
  end

  defp tools(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=library-tool]")
    |> LazyHTML.attribute("data-name")
  end

  defp shelves(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=library-shelf]")
    |> LazyHTML.attribute("data-shelf")
  end

  # Presses "N more categories" until every shelf is on the page.
  defp every_shelf(view) do
    case has_element?(view, "[data-testid=library-shelves-more]") do
      true ->
        view |> element("[data-testid=library-shelves-more]") |> render_click()
        every_shelf(view)

      false ->
        view
    end
  end

  defp shelf(view, key) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(
      ~s([data-testid=library-shelf][data-shelf="#{key}"] [data-testid=library-step-type])
    )
    |> LazyHTML.attribute("data-key")
    |> Enum.sort()
  end

  defp ours(view), do: Enum.filter(tools(view), &String.starts_with?(&1, "automation_test:"))

  defp used(view, key) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=library-top-row][href$='/steps/#{key}']")
    |> LazyHTML.text()
  end

  describe "reading" do
    test "its chips and skills load with the shelves, and count nothing before", ctx do
      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      for conn <- [ctx.site_conn, log_in(build_conn_for_host(), master)] do
        {:ok, view, html} = live(conn, @path)

        for key <- ~w(steps tools skills) do
          assert html =~ "library-count-#{key}-loading"
          refute counted(html, key) =~ ~r/\d/
        end

        refute html =~ "library-skills"
        refute html =~ "No skills yet"

        html = view |> settled() |> render()
        refute html =~ ~r/library-count-\w+-loading/
        for key <- ~w(steps tools skills), do: assert(counted(html, key) =~ ~r/[1-9]/)
        assert has_element?(view, "[data-testid=library-skill]")
      end
    end

    defp counted(html, key) do
      html
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-testid=library-count-#{key}]")
      |> LazyHTML.text()
    end

    test "it shows a skeleton first, and a failed read says so with Try again, which reads it again",
         ctx do
      {:ok, view, html} = live(ctx.site_conn, @path)
      assert html =~ "library-read-loading"
      render_async(view)
      refute has_element?(view, "[data-testid=library-read-loading]")

      ref = watch_telemetry([MishkaAutomationWeb.PageRead.failed_event()])
      rename!("mishka_automation_step_type_switches", "mishka_automation_step_type_switches_gone")

      log =
        capture_log(fn ->
          {:ok, failed, _html} = live(ctx.site_conn, @path)
          render_async(failed)
          send(self(), {:view, failed})
        end)

      assert_received {:view, failed}
      assert log =~ "could not read its shelves"
      assert_received {_event, ^ref, %{count: 1}, %{page: Index, part: :shelves}}
      assert has_element?(failed, "[data-testid=library-read-error]", "could not be read")
      refute has_element?(failed, "[data-testid=library-tool]")

      rename!("mishka_automation_step_type_switches_gone", "mishka_automation_step_type_switches")
      failed |> element("[data-testid=library-read-retry]") |> render_click()
      render_async(failed)

      refute has_element?(failed, "[data-testid=library-read-error]")
      assert has_element?(failed, "[data-testid=library-step-type]")
    end
  end

  describe "step types" do
    test "every registered step type is on its shelf, each opening its own page", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)
      view = every_shelf(view)
      installed = MishkaAutomation.Plugins.all(:step_types)

      assert has_element?(view, "[data-testid=library-count-steps]", "#{length(installed)}")

      for module <- installed do
        key = module.info().key

        assert has_element?(
                 view,
                 ~s([data-testid=library-step-type][data-key="#{key}"][href="#{MishkaAutomationWeb.Routes.step_type_path(key)}"])
               )
      end

      assert has_element?(view, "[data-testid=library-shelf]")
      assert has_element?(view, "[data-testid=library-missing-none]")
    end

    test "the tiles of a shelf fill the width the card has and the tools table follows its card",
         ctx do
      {:ok, view, html} = open(ctx.site_conn, @path)

      assert has_element?(view, "[data-testid=library-shelf]")
      # a tile is 104px wide at least, so its key and its name are not cut to a few letters
      assert html =~ "grid-cols-[repeat(auto-fill,minmax(104px,1fr))]"
      refute html =~ "grid-cols-6"

      # the tools table is a container: it drops Used by below 1040px and From below 760px of its own
      # width, and keeps the Tool column the room the board gives it
      assert html =~ ~s(id="tools")
      assert html =~ "@container"
      assert html =~ "@max-[1039px]:hidden"
      assert html =~ "min-[981px]:@max-[759px]:hidden"
      # the label of the source pick is read by a screen reader and takes no room of the page
      assert html =~ "relative [&amp;_label]:sr-only"
    end

    test "the core's own steps are on their shelves: Write to the log, Notify people, Wait",
         ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)

      for {key, label} <- [
            {"flow.log", "Write to the log"},
            {"cms.notify", "Notify people"},
            {"delay", "Wait"}
          ] do
        # The title is its name; the key a workflow writes stands small under it.
        tile = ~s([data-testid=library-step-type][data-key="#{key}"])
        assert has_element?(view, tile <> " [data-role=name]", label)
        refute has_element?(view, tile <> " [data-role=name]", key)
        assert has_element?(view, tile <> " [data-role=key]", key)
      end
    end

    test "Send an email, Send a message to a channel and Notify people are on the Messages shelf, after Actions",
         ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)

      assert ~w(logic actions messages ai) == shelves(view)
      assert has_element?(view, "[data-testid=library-shelves-more]", "3 more categories")

      assert ~w(logic actions messages ai people knowledge engine) ==
               view |> every_shelf() |> shelves()

      assert ~w(cms.notify cms.send_email cms.send_message discord.send_message slack.send_message telegram.send_message) ==
               shelf(view, "messages")

      refute "cms.notify" in shelf(view, "actions")
      assert "http" in shelf(view, "actions")

      assert attribute_words(
               view,
               "[data-shelf=messages] [data-testid=library-shelf-label]",
               "title"
             ) == ["Tell a person or a chat something. Most steps here reach outside the site."]

      assert view
             |> element("[data-testid=library-step-types-sub]")
             |> render()
             |> unmarked() =~ "on 7 shelves"

      {:ok, outside, _html} = open(ctx.site_conn, @path <> "?risk=outside")

      assert ~w(cms.send_email cms.send_message discord.send_message slack.send_message telegram.send_message) ==
               shelf(outside, "messages")

      {:ok, change, _html} = open(ctx.site_conn, @path <> "?risk=change")
      assert ["cms.notify"] == shelf(change, "messages")
    end

    test "a plugin that drops the Messages family puts its steps back on Actions, never on Engine",
         ctx do
      :ok = plug_in(:step_families, MishkaAutomation.Test.Hooks.ProbeMessagesDropped)
      {:ok, view, _html} = open(ctx.site_conn, @path)
      view = every_shelf(view)

      refute "messages" in shelves(view)
      assert ~w(cms.notify cms.send_email) -- shelf(view, "actions") == []
      assert ["engine" | _rest] = Enum.reverse(shelves(view))
      assert shelf(view, "engine") -- ~w(caught recover) == []
    end

    test "a plugin's own messages family takes the shelf by its key, with its own name", ctx do
      :ok = plug_in(:step_families, MishkaAutomation.Test.Hooks.ProbeMessagesReplaced)
      {:ok, view, _html} = open(ctx.site_conn, @path)

      assert [
               "cms.send_email",
               "discord.send_message",
               "slack.send_message",
               "telegram.send_message"
             ] ==
               shelf(view, "messages")

      assert has_element?(view, "[data-testid=library-shelf][data-shelf=messages]", "Notices")
      assert "cms.notify" in shelf(view, "actions")
    end

    test "Used the most counts the site's workflows, never another site's", ctx do
      other = create_site!()

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      other_opts = [actor: other_admin, tenant: other.id]
      project = create_project!(%{name: "Elsewhere"}, other_opts)

      for name <- ~w(One Two),
          do:
            create_workflow!(%{project_id: project.id, draft: draft(name, ["http"])}, other_opts)

      {:ok, view, _html} = open(ctx.site_conn, @path)
      assert used(view, "http") =~ "1 workflow"
    end

    test "a step type no plugin brings is listed as missing and drawn on its own shelf", ctx do
      create_workflow!(
        %{project_id: ctx.project.id, draft: draft("Old one", ["gone_type"])},
        ctx.opts
      )

      {:ok, view, _html} = open(ctx.site_conn, @path)

      assert has_element?(view, "[data-testid=library-missing]", "Gone type")
      refute has_element?(view, "[data-testid=library-step-type][phx-mounted]")
      view |> element("[data-testid=library-shelves-more]") |> render_click()
      assert has_element?(view, ~s([data-testid=library-shelf][data-shelf=missing]))
      assert has_element?(view, "[data-testid=library-step-type][phx-mounted*=focus]")

      assert has_element?(
               view,
               ~s([data-testid=library-step-type][data-key=gone_type][data-risk=missing])
             )
    end

    test "a workflow made while the page is open is counted without a reload", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)
      refute used(view, "delay") =~ "workflow"

      create_workflow!(%{project_id: ctx.project.id, draft: draft("Pause", ["delay"])}, ctx.opts)

      # The change is a broadcast to the page; the read it asks for is a message to itself.
      render(view)
      assert used(view, "delay") =~ "1 workflow"
    end

    test "a step type turned off in another tab fades on its shelf without a reload", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)
      delay = ~s([data-testid=library-step-type][data-key="delay"])
      refute view |> element(delay) |> render() =~ "opacity-45"

      MishkaAutomation.turn_step_type_off!("delay", "Not here", ctx.opts)
      # The change is a broadcast to the page; the read it asks for is a message to itself.
      settled(view)

      assert view |> element(delay) |> render() =~ "opacity-45"
    end

    test "the risk chips keep one class, and a class with none says so with a way back", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)

      view |> element("[data-testid=library-risk-outside]") |> render_click()
      assert_patch(view, @path <> "?risk=outside")
      assert has_element?(view, ~s([data-testid=library-step-type][data-risk=outside]))
      refute has_element?(view, ~s([data-testid=library-step-type][data-risk=flow]))

      {:ok, view, _html} = open(ctx.site_conn, @path <> "?risk=missing&q=zzz")
      assert has_element?(view, "[data-testid=library-step-types-empty]")

      view |> element("[data-testid=library-step-types-empty] button") |> render_click()
      assert_patch(view, @path)
      refute has_element?(view, "[data-testid=library-step-types-empty]")
    end
  end

  describe "search" do
    test "the words find step types and tools, each count saying how many of all", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=project:update_")

      assert ours(view) |> length() == 9
      assert has_element?(view, "[data-testid=library-count-tools]", "9")
      assert has_element?(view, "[data-testid=library-step-types-empty]")

      view |> element("[data-testid=library-clear-q]") |> render_click()
      assert_patch(view, @path)
      assert has_element?(view, "[data-testid=library-step-type]")
    end

    test "a word nobody holds leaves every list empty with its own way back", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=nothing-is-called-this")

      assert has_element?(view, "[data-testid=library-tools-empty]")
      assert has_element?(view, "[data-testid=library-skills-empty] button", "Show all skills")
      assert has_element?(view, "[data-testid=library-skills-empty]", "Nothing fits")

      view |> element("[data-testid=library-tools-empty] button") |> render_click()
      assert_patch(view, @path)
      assert has_element?(view, "[data-testid=library-tool]")
    end
  end

  describe "clearing the search" do
    defp typed(view, text) do
      view
      |> form("[data-testid=library-search] form")
      |> render_change(%{"form" => %{"q" => text}})

      render(view)
    end

    defp box(view),
      do: attribute_words(view, "[data-testid=library-search] input[name='form[q]']", "value")

    test "Clear the search empties the box the words were typed in", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)
      typed(view, "project:update_")
      assert_patch(view, @path <> "?q=project%3Aupdate_")
      assert box(view) == ["project:update_"]

      view |> element("[data-testid=library-clear-q]") |> render_click()
      assert_patch(view, @path)
      assert box(view) in [[], [""]]
      assert has_element?(view, "[data-testid=library-step-type]")
    end

    test "a list's own way back empties the box too", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)
      typed(view, "nothing-is-called-this")
      assert_patch(view)

      view |> element("[data-testid=library-tools-empty] button") |> render_click()
      assert_patch(view, @path)
      assert box(view) in [[], [""]]
      assert has_element?(view, "[data-testid=library-tool]")
    end
  end

  describe "tools" do
    test "a part of a tool's name finds it, kept in the address, with the default tabs too",
         ctx do
      master = log_in(build_conn_for_host(), create_user_with_permissions!(["admin:dashboard:*"]))

      for conn <- [ctx.site_conn, master] do
        {:ok, view, _html} = open(conn, @path)

        view
        |> form("[data-testid=library-source] form")
        |> render_change(%{"form" => %{"source" => "all", "tq" => "PROJECT:UPDATE_"}})

        assert_patch(view, @path <> "?" <> URI.encode_query(tq: "PROJECT:UPDATE_"))
        assert length(tools(view)) == 9
        assert Enum.all?(tools(view), &String.starts_with?(&1, "automation_test:project:update_"))

        {:ok, view, _html} = open(conn, @path <> "?pol=ask&tq=automation_test:project:")
        assert "automation_test:project:update_1" in tools(view)
        refute "automation_test:project:read" in tools(view)

        {:ok, view, _html} = open(conn, @path <> "?tq=" <> URI.encode_www_form(@create))
        assert tools(view) == [@create]

        {:ok, view, _html} = open(conn, @path <> "?tq=a+project+of+the")
        assert tools(view) == []
        assert has_element?(view, "[data-testid=library-tools-empty]", "No tool named")
      end
    end

    test "the source pick lists the sources the header counts, one only derived from actions too",
         ctx do
      # Automation brings only actions derived from its resources: its test operations go.
      {:ok, _gone} =
        MishkaInstaller.Event.Event.unregister(:name, MishkaAutomation.Test.Hooks.Tools, false)

      :ok = plug_in("agent:actions", MishkaAutomation.Hooks.AgentActions)

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

      {:ok, view, _html} = open(ctx.site_conn, @path)
      {header, sources} = source_pick(view)

      assert Enum.count(sources, &(elem(&1, 1) > 0)) == header.sources
      assert Enum.sum_by(sources, &elem(&1, 1)) == header.tools
      refute "Mishka Automation" in (Tools.all() |> Tools.sources() |> Enum.map(&elem(&1, 0)))

      assert {"Mishka Automation", derived, _listed} =
               List.keyfind(sources, "Mishka Automation", 0)

      assert derived > 0

      view
      |> form("[data-testid=library-source] form")
      |> render_change(%{"form" => %{"source" => "Mishka Automation"}})

      assert_patch(view, @path <> "?" <> URI.encode_query(source: "Mishka Automation"))
      assert Enum.all?(tools(view), &String.starts_with?(&1, "automation:"))
    end

    test "the source pick lists a site's outside server, with the tools it brings", ctx do
      outside =
        MishkaAutomation.Test.OutsideServer.start!(
          tools: [
            MishkaAutomation.Test.OutsideServer.tool("list_issues", read: true),
            MishkaAutomation.Test.OutsideServer.tool("close_issue")
          ]
        )

      MishkaAutomation.HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
        opts(ctx)
      )
      |> Ash.create!()

      :ok = MishkaAutomation.Test.Engine.drain()
      {:ok, view, _html} = open(ctx.site_conn, @path)
      {header, sources} = source_pick(view)

      assert Enum.count(sources, &(elem(&1, 1) > 0)) == header.sources
      assert Enum.sum_by(sources, &elem(&1, 1)) == header.tools

      [server] =
        for tool <- MishkaAutomation.Hub.Servers.library(ctx.site.id), uniq: true, do: tool.source

      assert {server, 2, 2} in sources
    end

    test "the header, the source pick and the table say how many are offered of the ones listed",
         ctx do
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :never)
      {:ok, view, _html} = open(ctx.site_conn, @path)
      {header, sources} = source_pick(view)

      assert header.listed == listed(view)
      assert header.tools < header.listed
      assert Enum.sum_by(sources, &elem(&1, 1)) == header.tools
      assert Enum.sum_by(sources, &elem(&1, 2)) == header.listed

      assert header.tools + line_count(view, "library-tools-held") +
               line_count(view, "library-tools-persons") == header.listed

      source = Tools.of(@create).source
      assert {^source, offered, of} = List.keyfind(sources, source, 0)
      assert offered < of

      view
      |> form("[data-testid=library-source] form")
      |> render_change(%{"form" => %{"source" => source}})

      assert_patch(view, @path <> "?" <> URI.encode_query(source: source))
      assert listed(view) == of
    end

    test "each tool's default follows what it does, and a delete it cannot undo asks first",
         ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=automation_test")

      for {name, policy} <- [
            {"automation_test:project:read", "alone"},
            {@create, "alone"},
            {"automation_test:project:publish", "ask"},
            {@destroy, "ask"}
          ] do
        assert has_element?(
                 view,
                 ~s([data-testid=library-tool][data-name="#{name}"][data-policy=#{policy}])
               )
      end

      assert has_element?(
               view,
               ~s([data-testid=library-tool-name][href="/admin/dashboard/automation/library/tools/#{URI.encode(@create, &URI.char_unreserved?/1)}"])
             )
    end

    test "Used by and Calls today come from the steps that call each tool, and follow a new call",
         ctx do
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :alone)

      tool_step = %{
        "id" => "use",
        "group" => "main",
        "type" => "cms.tool_call",
        "name" => "Make one",
        "retry" => %{"max_attempts" => 1},
        "settings" => %{"tool" => @create, "args" => %{"name" => "Made"}}
      }

      workflow =
        published_workflow!(
          %{
            project_id: ctx.project.id,
            draft: Map.put(draft("Makes projects", []), "steps", [tool_step])
          },
          ctx.opts
        )

      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=automation_test")
      assert cell(view, @create, "used") == "1 workflow"
      assert cell(view, @create, "used-workflows") == "1 workflow"

      assert has_element?(
               view,
               ~s([data-name="#{@create}"] a[data-testid=library-tool-used-workflows][href="#{Routes.tool_path(@create, "used")}"])
             )

      refute has_element?(view, ~s([data-name="#{@create}"] [data-testid=library-tool-unused]))
      assert cell(view, @create, "calls") =~ "0"
      assert cell(view, @destroy, "used") == "Not used yet"
      refute render(view) =~ "nobody"
      refute has_element?(view, "[data-testid=library-tools-sample]")

      ref = watch_telemetry([LivePage.settled_event()])
      start_run!(%{workflow_id: workflow.id, input: %{}}, ctx.opts)
      drain()
      assert_receive {_event, ^ref, _measurements, %{page: Index}}

      assert cell(view, @create, "calls") =~ "1"
    end

    test "ten to a page, the last page saying so", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=automation_test")
      assert length(ours(view)) == 10

      view |> element("[data-testid=library-page]", "Next") |> render_click()
      assert_patch(view, @path <> "?page=2&q=automation_test")
      assert length(ours(view)) == 3

      render_click(view, "page", %{"page" => "3"})
      assert render(view) =~ "This is the last page."
    end

    test "a long list shows a window of pages with gaps, not every page", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)
      [1 | _] = first = page_numbers(view)
      last = List.last(first)
      assert last > 7, "the suite's catalog fills more than seven pages"
      assert length(first) < last

      render_click(view, "page", %{"page" => "5"})
      assert page_numbers(view) == [1, 3, 4, 5, 6, 7, last]
      assert has_element?(view, "[data-testid=library-page][data-page='5'][aria-current=page]")
      assert has_element?(view, "[data-testid=library-pages-gap][data-shows=all]")
      refute has_element?(view, "[data-testid=library-page][data-page='2']")
      refute has_element?(view, "[data-testid=library-page][data-page='#{last - 1}']")
    end

    test "a locked tool is one control with the lock in Never, and its risk wraps in its cell",
         ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=" <> URI.encode_www_form(@locked))
      row = ~s([data-testid=library-tool][data-name="#{@locked}"])
      html = view |> render() |> LazyHTML.from_fragment()

      assert html
             |> LazyHTML.query(row <> " [data-testid=library-tool-default] [role=group]")
             |> Enum.count() == 1

      refute has_element?(view, "[data-testid=library-tool-cap]")

      assert has_element?(
               view,
               row <> " [data-testid=library-tool-policy-never][data-lock][aria-pressed=true]"
             )

      assert has_element?(
               view,
               row <>
                 ~s( [data-testid=library-tool-policy-alone][disabled][aria-label*="locked to"])
             )

      [risk] =
        html
        |> LazyHTML.query(row <> " [data-testid=library-tool-risk] > span")
        |> LazyHTML.attribute("class")

      assert risk =~ "max-w-full"
      refute risk =~ "whitespace-nowrap"
    end

    test "a tool a person runs counts as a person's, not as Never or held back", ctx do
      query = "&q=" <> URI.encode_www_form(@locked)

      {:ok, view, _html} = open(ctx.site_conn, @path <> "?pol=person" <> query)
      assert @locked in tools(view)

      assert view |> element("[data-testid=library-tools-persons]") |> render() |> unmarked() =~
               ~r/under .+A person(&#39;|')s.+, not under .+Never/

      {:ok, view, _html} = open(ctx.site_conn, @path <> "?pol=never" <> query)
      refute @locked in tools(view)
    end

    test "Asks first and Never filter by the default, and a source by where it comes from",
         ctx do
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@create), :never)
      {:ok, view, _html} = open(ctx.site_conn, @path <> "?pol=never&q=automation_test")
      assert ours(view) == [@create]

      {:ok, view, _html} = open(ctx.site_conn, @path <> "?pol=ask&q=automation_test")
      updates = for n <- 1..9, do: "automation_test:project:update_#{n}"

      asked = ["automation_test:project:publish", @destroy | updates]
      assert length(ours(view)) == 10
      assert Enum.all?(ours(view), &(&1 in asked))

      source = Tools.of(@create).source
      {:ok, view, _html} = open(ctx.site_conn, @path <> "?" <> URI.encode_query(source: source))
      assert Enum.all?(tools(view), &(Tools.of(&1).source == source))
    end

    test "a new default is asked first, kept for the site, and Undo puts the old one back",
         ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=automation_test")

      view
      |> element(~s([data-name="#{@create}"] [data-testid=library-tool-policy-ask]))
      |> render_click()

      assert unmarked(render(view)) =~
               ~s(Set &quot;#{Tools.name_of(@create)}&quot; to &quot;Asks first&quot;?)

      assert StandIns.tool_policies(ctx.site.id) == %{}

      render_submit(view, "question_confirm", %{})
      assert StandIns.tool_policies(ctx.site.id) == %{@create => :ask}

      assert has_element?(
               view,
               ~s([data-testid=library-tool][data-name="#{@create}"][data-policy=ask])
             )

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      # Undo is a message the toast sends to the page; the next render follows it.
      render(view)
      assert StandIns.tool_policies(ctx.site.id) == %{}

      assert has_element?(
               view,
               ~s([data-testid=library-tool][data-name="#{@create}"][data-policy=alone])
             )

      other = create_site!()
      assert StandIns.tool_policies(other.id) == %{}
    end

    test "a locked tool stays with a person and nothing is kept", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=" <> URI.encode_www_form(@locked))

      for choice <- ~w(alone ask) do
        assert has_element?(
                 view,
                 ~s([data-name="#{@locked}"] [data-testid=library-tool-policy-#{choice}][disabled][aria-disabled=true])
               )
      end

      render_click(view, "policy", %{"name" => @locked, "policy" => "alone"})

      assert render(view) =~ "is locked to &quot;Never&quot;"
      assert StandIns.tool_policies(ctx.site.id) == %{}
    end

    test "a person without the settings area reads the tools and is refused a change", ctx do
      conn =
        narrow_conn(ctx.site, [
          "admin:dashboard:automation:library",
          "admin:dashboard:automation:workflow"
        ])

      {:ok, view, _html} = open(conn, @path <> "?q=automation_test")
      assert length(ours(view)) == 10

      view
      |> element(~s([data-name="#{@create}"] [data-testid=library-tool-policy-never]))
      |> render_click()

      render_submit(view, "question_confirm", %{})
      assert render(view) =~ "It needs the Automation settings area."
      assert StandIns.tool_policies(ctx.site.id) == %{}
    end
  end

  describe "a master" do
    setup %{site: site} do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      other = create_site!(name: "elsewhere")

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      opts = [actor: other_admin, tenant: other.id]
      project = create_project!(%{name: "Elsewhere"}, opts)
      create_workflow!(%{project_id: project.id, draft: draft("There", ["http"])}, opts)

      %{
        master: master,
        other: other,
        master_conn: log_in(build_conn_for_host(), master),
        site: site
      }
    end

    test "on All sites the source pick lists the sources the header counts", ctx do
      {:ok, view, _html} = open(ctx.master_conn, @path)
      {header, sources} = source_pick(view)

      assert length(sources) == header.sources
      assert Enum.sum_by(sources, &elem(&1, 1)) == header.tools
      assert header.tools == header.listed
      assert Enum.all?(sources, fn {_source, offered, listed} -> offered == listed end)
    end

    test "on All sites counts every site, and a choice is the default of every site", ctx do
      {:ok, view, _html} = open(ctx.master_conn, @path <> "?q=automation_test")
      assert unmarked(used(view, "http")) =~ "2 workflows"
      # A tool's use is one site's: on All sites it is not counted, never "Not used yet".
      assert cell(view, @create, "used") == "—"
      refute has_element?(view, "[data-testid=library-tool-unused]")

      view
      |> element(~s([data-name="#{@create}"] [data-testid=library-tool-policy-ask]))
      |> render_click()

      render_submit(view, "question_confirm", %{})

      assert unmarked(render(view)) =~ "on every site."
      assert StandIns.tool_policies(nil) == %{@create => :ask}
      assert StandIns.tool_policies(ctx.other.id) == %{@create => :ask}
    end

    test "on All sites a looser default needs a why, and the master's log keeps the line", ctx do
      {:ok, _set} = StandIns.set_tool_policy(ctx.master, nil, Tools.of(@create), :never)
      {:ok, view, _html} = open(ctx.master_conn, @path <> "?q=automation_test")

      view
      |> element(~s([data-name="#{@create}"] [data-testid=library-tool-policy-ask]))
      |> render_click()

      render_submit(view, "question_confirm", %{"reason" => ""})
      assert StandIns.tool_policies(nil) == %{@create => :never}

      render_submit(view, "question_confirm", %{"reason" => "Editors check every run"})
      assert StandIns.tool_policies(nil) == %{@create => :ask}

      lines =
        MishkaCmsCore.Activity.Query.page(%{
          site_id: nil,
          limit: 20,
          resource: to_string(MishkaAutomation.ToolChange)
        })

      assert [%{site_id: nil, action: :tool_policy, severity: :warn} = line] = lines
      assert unmarked(line.message) =~ "Never to Asks first."
      assert unmarked(line.message) =~ "Why: Editors check every run"
      assert line.user_id == ctx.master.id
    end

    test "a default set on All sites reaches an open page of a site that set another tool",
         ctx do
      {:ok, _set} =
        StandIns.set_tool_policy(
          ctx.admin,
          ctx.site.id,
          Tools.of("automation_test:project:read"),
          :ask
        )

      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=automation_test")
      ref = watch_telemetry([LivePage.settled_event()])

      {:ok, _set} = StandIns.set_tool_policy(ctx.master, nil, Tools.of(@create), :never)
      assert_receive {_event, ^ref, _measurements, %{page: Index}}

      for {name, policy} <- [{@create, "never"}, {"automation_test:project:read", "ask"}] do
        assert has_element?(
                 view,
                 ~s([data-testid=library-tool][data-name="#{name}"][data-policy=#{policy}])
               )
      end
    end

    test "on a picked site counts that site alone and keeps the choice there", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.site.id)

      {:ok, view, _html} = open(ctx.master_conn, @path <> "?q=automation_test")
      assert used(view, "http") =~ "1 workflow"

      view
      |> element(~s([data-name="#{@create}"] [data-testid=library-tool-policy-never]))
      |> render_click()

      render_submit(view, "question_confirm", %{})
      assert StandIns.tool_policies(ctx.site.id) == %{@create => :never}
      assert StandIns.tool_policies(ctx.other.id) == %{}
    end
  end

  describe "How one step is put together" do
    defp part(view, key),
      do:
        view
        |> element("[data-testid=library-anatomy-part][data-part=#{key}]")
        |> render()
        |> String.replace("</div>", " ")
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
        |> unmarked()
        |> String.split()
        |> Enum.join(" ")

    test "says what each part holds while the site has no AI step", ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)

      assert has_element?(view, "[data-testid=library-anatomy]", "An AI step")
      assert part(view, "tools") =~ "each runs alone or asks first"
      assert has_element?(view, "[data-testid=library-open-builder][href$='/workflows']")
    end

    test "draws the fullest AI step of the workflow changed last, for its site only", ctx do
      stand_in = MishkaAutomation.Test.AI.stand_in!()
      MishkaAutomation.Test.AI.provider!(stand_in, ctx.opts)

      ai = %{
        "prompt" => "Tidy the drafts",
        "tools" => ["blog:blog_post:read", "blog:blog_post:update"],
        "ask_before" => ["blog:blog_post:update"],
        "skills" => ["house-style"],
        "max_cost" => 0.4,
        "rounds" => 12
      }

      steps = [
        %{"id" => "a", "group" => "main", "type" => "ai.generate", "name" => "Plain"},
        %{
          "id" => "b",
          "group" => "main",
          "type" => "ai.agent",
          "name" => "Draft the post",
          "settings" => ai
        }
      ]

      workflow =
        create_workflow!(
          %{project_id: ctx.project.id, draft: Map.put(draft("Desk", []), "steps", steps)},
          ctx.opts
        )

      {:ok, view, _html} = open(ctx.site_conn, @path)
      assert has_element?(view, "[data-testid=library-anatomy]", "Draft the post")
      assert part(view, "model") =~ "stand-in-small effort medium · falls back to stand-in-large"
      assert part(view, "tools") =~ "2 tools 1 run alone · 1 ask first"
      assert part(view, "skills") =~ "1 skill house-style"
      assert part(view, "guard") =~ "$0.40 a run at most 12 rounds"

      assert has_element?(
               view,
               "[data-testid=library-open-builder][href*='#{workflow.id}/edit'][href*='step=b']"
             )

      assert Anatomy.read(create_site!().id, ctx.admin).builder == nil

      {_read, asked} =
        MishkaAutomation.Test.Case.queries(fn ->
          Anatomy.read(ctx.site.id, ctx.admin)
        end)

      assert length(asked) == 6

      # What a bot runs as opens in no builder, and a person who only watches a project changes none.
      MishkaAutomation.make_bot!(%{name: "Helper", job: "Answers from the notes."}, ctx.opts)
      assert Anatomy.read(ctx.site.id, ctx.admin).title == "Draft the post"

      area = ["admin:dashboard:automation:workflow"]

      for {role, title} <- [viewer: "An AI step", editor: "Draft the post"] do
        person = create_user_with_permissions!(area, site_id: ctx.site.id)

        MishkaAutomation.add_member!(
          %{project_id: ctx.project.id, user_id: person.id, role: role},
          ctx.opts
        )

        assert Anatomy.read(ctx.site.id, person).title == title
      end
    end

    test "the evals button counts the real suites, and is a link to Evals for who may open it",
         ctx do
      {:ok, view, _html} = open(ctx.site_conn, @path)
      render_async(view)
      evals = "a[data-testid=library-evals][href='#{MishkaAutomationWeb.Routes.evals_path()}']"
      assert view |> element(evals) |> render() =~ "Evals: not run yet"
    end
  end

  describe "skills" do
    defp skill_md(name, words),
      do: "---\nname: #{name}\ndescription: #{words}\n---\nFollow the house rules."

    defp skill!(ctx, name, category, live?, opts \\ nil) do
      opts = opts || ctx.opts

      skill =
        MishkaAutomation.create_skill!(
          %{
            title: String.capitalize(name),
            category: category,
            files: [%{path: "SKILL.md", text: skill_md(name, "When #{name} applies.")}]
          },
          opts
        )

      if live?,
        do: MishkaAutomation.skill_go_live!(skill, 1, %{unchecked: true}, opts),
        else: skill
    end

    # The skills packages bring are on every site's shelf.
    defp packaged, do: Enum.map(MishkaAutomation.Skills.plugins(), & &1.slug)

    defp ids(view),
      do: view |> skills() |> Enum.map(&LazyHTML.attribute(&1, "data-skill")) |> List.flatten()

    test "lists the site's skills and the global ones, never another site's, and marks a draft",
         ctx do
      skill!(ctx, "house-style", "writing", true)
      skill!(ctx, "refund-rules", "support", false)
      master = create_user_with_permissions!(["admin:dashboard:*"])

      MishkaAutomation.Skill
      |> Ash.Changeset.for_create(
        :master_create,
        %{
          site_id: nil,
          files: [%{path: "SKILL.md", text: skill_md("global-tone", "Any reply.")}]
        },
        actor: master
      )
      |> Ash.create!()

      other = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      MishkaAutomation.create_skill!(
        %{files: [%{path: "SKILL.md", text: skill_md("secret-style", "Never here.")}]},
        actor: admin,
        tenant: other.id
      )

      {:ok, view, _html} = open(ctx.site_conn, @path)

      assert ids(view) -- packaged() == ["global-tone", "house-style", "refund-rules"]
      assert has_element?(view, ~s([data-skill="refund-rules"] [data-testid=library-skill-draft]))
      refute has_element?(view, ~s([data-skill="house-style"] [data-testid=library-skill-draft]))
      assert has_element?(view, ~s([data-skill="house-style"]), "When house-style applies.")

      assert has_element?(
               view,
               ~s([data-skill="house-style"] [data-testid=library-skill-size]),
               "tokens to a call"
             )

      # A long word of its description breaks inside its card.
      assert has_element?(
               view,
               ~s([data-skill="house-style"] [data-testid=library-skill-when][class*="overflow-wrap:anywhere"])
             )

      # A skill no run has reached has no share yet, not a share of zero.
      assert has_element?(view, ~s([data-skill="house-style"]), "no run reached it yet")
      refute unmarked(render(view)) =~ "in 0% of"

      assert render(view) =~ "instructions that go with every call of the steps that name it"
      refute render(view) =~ "secret-style"

      render_click(view, "cat", %{"cat" => "support"})
      assert_patch(view, @path <> "?cat=support")
      render_async(view)
      assert ids(view) -- packaged() == ["refund-rules"]

      assert has_element?(
               view,
               ~s(a[data-skill="refund-rules"][href="#{Routes.skill_path("refund-rules")}"])
             )
    end

    defp all_sites(ctx) do
      master = create_user_with_permissions!(["*"])
      other = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
      skill!(ctx, "house-style", "writing", true)
      theirs = skill!(ctx, "house-style", "support", true, actor: admin, tenant: other.id)

      Map.merge(ctx, %{
        other: other,
        theirs: theirs,
        their_opts: [actor: admin, tenant: other.id],
        master_conn: log_in(build_conn_for_host(), master)
      })
    end

    defp card(site), do: ~s(a[href="#{Routes.skill_path("house-style", nil, site.id)}"])

    test "on All sites a master sees each site's, with its name, and opens it as that site's",
         ctx do
      ctx = all_sites(ctx)
      {:ok, view, _html} = open(ctx.master_conn, @path)

      assert ids(view) -- packaged() == ["house-style", "house-style"]

      for site <- [ctx.site, ctx.other],
          do:
            assert(
              has_element?(view, "#{card(site)} [data-testid=library-skill-site]", site.name)
            )

      {:ok, view, _html} = open(ctx.master_conn, @path <> "?q=" <> URI.encode(ctx.other.name))
      assert ids(view) == ["house-style"]
      assert has_element?(view, card(ctx.other))

      {:ok, view, _html} = open(ctx.master_conn, @path <> "?cat=writing")
      assert has_element?(view, card(ctx.site))
      refute has_element?(view, card(ctx.other))

      {:ok, page, _html} =
        live(ctx.master_conn, Routes.skill_path("house-style", nil, ctx.other.id))

      assert has_element?(page, "[data-testid=skill-site-name]", ctx.other.name)

      {:ok, site_view, _html} = open(ctx.site_conn, @path)
      refute has_element?(site_view, "[data-testid=library-skill-site]")
      assert Enum.count(ids(site_view), &(&1 == "house-style")) == 1
    end

    test "on All sites they are twenty a page, in as many queries for one as for thirty", ctx do
      ctx = all_sites(ctx)
      library = &MishkaAutomation.Skills.library/2
      {_read, few} = MishkaAutomation.Test.Case.queries(fn -> library.(nil, per: 20) end)

      for n <- 11..38,
          do:
            skill!(ctx, "style-#{n}", "writing", false, (rem(n, 2) == 0 && ctx.their_opts) || nil)

      {read, many} = MishkaAutomation.Test.Case.queries(fn -> library.(nil, per: 20) end)
      assert length(many) <= length(few)
      assert %{cards: cards, all: all, found: found} = read
      assert length(cards) == 20 and all == 30 + length(packaged()) and found == all

      {:ok, view, _html} = open(ctx.master_conn, @path <> "?q=style-")
      first = ids(view)
      assert length(first) == 20

      view
      |> element("[data-testid=library-skill-pages-button][data-page='2']")
      |> render_click()

      render_async(view)
      assert length(ids(view)) == 8
      assert ids(view) -- first == ids(view)
    end

    test "on All sites a site's change is drawn in place", ctx do
      ctx = all_sites(ctx)
      {:ok, view, _html} = open(ctx.master_conn, @path)
      ref = watch_telemetry([LivePage.settled_event()])

      MishkaAutomation.turn_skill_off!(ctx.theirs, "Out of date", ctx.their_opts)
      assert_receive {_settled, ^ref, _, _}
      render_async(view)
      assert has_element?(view, "#{card(ctx.other)} [data-testid=library-skill-off]")
      refute has_element?(view, "#{card(ctx.site)} [data-testid=library-skill-off]")
    end

    test "a shelf with none says so, and never that a search found nothing" do
      shelf = fn assigns ->
        (&Parts.skills/1) |> render_component(assigns) |> unmarked()
      end

      empty = %{cards: [], found: 0, hits: 0, all: 0, categories: []}
      none = shelf.(skills: empty)
      assert none =~ "No skills yet" and none =~ "library-new-skill-card"
      refute none =~ "Show all skills"
      refute none =~ "Nothing fits"

      assert shelf.(skills: %{empty | all: 3}, q: "tea") =~ ~s(Nothing fits &quot;tea&quot;)
    end

    test "the chips are the site's categories, those past six behind a press, and follow a change",
         ctx do
      names = for n <- 1..6, do: "Shelf #{n}"
      categories = for name <- names, do: MishkaAutomation.add_skill_category!(name, ctx.opts)
      last = List.last(categories)
      skill!(ctx, "house-style", "Shelf 6", false)

      {:ok, view, _html} = open(ctx.site_conn, @path)
      assert has_element?(view, "[data-testid=library-cat-writing]", "Writing")
      refute has_element?(view, "[data-testid=library-cat-#{last.id}]")

      assert view |> element("[data-testid=library-cat-more]") |> render_click() |> unmarked() =~
               "Fewer categories"

      view |> element("[data-testid=library-cat-#{last.id}]", "1") |> render_click()
      assert_patch(view, @path <> "?cat=#{last.id}")
      assert view |> settled() |> ids() == ["house-style"]

      ref = watch_telemetry([LivePage.settled_event()])
      MishkaAutomation.rename_skill_category!(last, "Archive", ctx.opts)
      assert_receive {_settled, ^ref, _, _}
      assert view |> settled() |> has_element?("[data-testid=library-cat-#{last.id}]", "Archive")

      {:ok, view, _html} = open(ctx.site_conn, @path <> "?q=archive")
      assert ids(view) == ["house-style"]
    end

    defp row(value), do: ~s([data-testid=library-category][data-category="#{value}"])

    defp act(view, value, what),
      do:
        view |> element("#{row(value)} [data-testid=library-category-#{what}]") |> render_click()

    defp order(view) do
      view
      |> settled()
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=library-category]")
      |> LazyHTML.attribute("data-category")
    end

    test "Manage categories adds, arranges, hides, renames and deletes", ctx do
      moved = skill!(ctx, "house-style", "support", false)
      {:ok, view, _html} = open(ctx.site_conn, @path)
      view |> element("[data-testid=library-categories]") |> render_click()
      assert order(view) == ["writing", "engineering", "support"]
      refute has_element?(view, "#{row("writing")} [data-testid=library-category-delete]")

      add = &(view |> form("form[id^=skill-category-new-]") |> render_submit(%{"form" => &1}))
      add.(%{"name" => "Marketing"})
      assert [_writing, _engineering, _support, id] = order(view)
      assert has_element?(view, row(id), "Marketing")
      assert add.(%{"name" => "marKETing"}) |> unmarked() =~ "is there already"

      act(view, id, "up")
      assert order(view) == ["writing", "engineering", id, "support"]

      assert view |> element("[data-testid=library-category-said]") |> render() |> unmarked() =~
               "is number 3 of 4"

      act(view, "writing", "up")
      assert ["writing" | _rest] = order(view)

      act(view, id, "hide")
      assert has_element?(settled(view), row(id), "hidden")
      refute has_element?(view, "[data-testid=library-cat-#{id}]")
      act(view, id, "hide")
      assert has_element?(settled(view), "[data-testid=library-cat-#{id}]")
      act(view, "support", "hide")
      assert has_element?(settled(view), "[data-testid=library-cat-support]")

      act(view, id, "rename")

      view
      |> settled()
      |> form("#{row(id)} [data-testid=library-category-rename-form] form")
      |> render_submit(%{"form" => %{"name" => "Campaigns"}})

      assert has_element?(settled(view), row(id), "Campaigns")

      Ash.Changeset.for_update(moved, :sort, %{category: id}) |> Ash.update!(authorize?: false)
      {:ok, view, _html} = open(ctx.site_conn, @path)
      act(view, id, "delete")

      assert has_element?(
               view,
               "[data-testid=library-category-move-form]",
               "Where do its skills go?"
             )

      view
      |> element("[data-testid=library-category-move-form] [phx-hook$=SearchSelect]")
      |> render_hook("relation_select", %{
        "field" => "move_to",
        "id" => "writing",
        "label" => "Writing"
      })

      view
      |> form("[data-testid=library-category-move-form] form")
      |> render_submit()

      assert order(view) == ["writing", "engineering", "support"]

      assert %{category: "writing"} =
               Ash.get!(MishkaAutomation.Skill, moved.id, authorize?: false)
    end

    test "an empty category is deleted after a question", ctx do
      %{id: id} = MishkaAutomation.add_skill_category!("Marketing", ctx.opts)
      {:ok, view, _html} = open(ctx.site_conn, @path)
      assert view |> act(id, "delete") |> unmarked() =~ "This cannot be taken back."
      render_submit(view, "question_confirm", %{})
      refute id in order(view)
    end

    test "a master on All sites manages the list for every site; a reader manages none", ctx do
      ctx = all_sites(ctx)
      MishkaAutomation.add_skill_category!("Theirs", ctx.their_opts)
      {:ok, view, _html} = open(ctx.master_conn, @path)
      assert length(order(view)) == 3

      view
      |> form("form[id^=skill-category-new-]")
      |> render_submit(%{"form" => %{"name" => "Legal"}})

      assert [_writing, _engineering, _support, id] = order(view)
      {:ok, site_view, _html} = open(ctx.site_conn, @path)
      assert has_element?(site_view, row(id), "for every site, kept by a master")
      refute has_element?(site_view, "#{row(id)} [data-testid=library-category-rename]")

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      html =
        render_component(&Parts.skills/1,
          skills: %{cards: [], found: 0, hits: 0, all: 0, categories: []},
          writer?: false
        )

      refute html =~ "library-categories"
      refute MishkaAutomation.Skills.Page.writer?(reader)
    end

    test "shows seven at first and every one on Show all", ctx do
      for n <- 1..8, do: skill!(ctx, "style-#{n}", "writing", false)

      {:ok, view, _html} = open(ctx.site_conn, @path)
      assert length(skills(view)) == 7

      view |> element("[data-testid=library-skills-more]") |> render_click()
      assert_patch(view, @path <> "?all=yes")
      render_async(view)
      assert length(ids(view) -- packaged()) == 8
    end
  end

  defp skills(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=library-skill]")
    |> Enum.to_list()
  end

  defp page_numbers(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=library-page][data-page]")
    |> LazyHTML.attribute("data-page")
    |> Enum.map(&String.to_integer/1)
  end

  defp cell(view, name, part) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s([data-name="#{name}"] [data-testid=library-tool-#{part}]))
    |> LazyHTML.text()
    |> String.trim()
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    {:ok, view, render_async(view)}
  end

  # The header's "L tools are listed below. N of them, from M sources", and the source pick's
  # choices but "All", as `{source, offered, listed}`, its "All M sources" checked against the
  # pick's own number of choices.
  defp source_pick(view) do
    html = view |> render() |> LazyHTML.from_fragment()
    sub = html |> LazyHTML.query("[data-testid=library-tools-sub]") |> LazyHTML.text()

    [listed, tools, sources] =
      Regex.run(
        ~r/([\d,]+) tools are listed below\. ([\d,]+) of them, from (\d+)(?: of the \d+)? sources?/,
        unmarked(sub),
        capture: :all_but_first
      )

    options = LazyHTML.query(html, "[data-testid=library-source] select option")
    labels = Enum.map(options, &(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))

    [all | picks] =
      options
      |> LazyHTML.attribute("value")
      |> Enum.zip(labels)
      |> Enum.reject(&(elem(&1, 0) == ""))

    picked =
      for {source, label} <- picks do
        [offered, of] =
          Regex.run(~r/· ([\d,]+) offered of ([\d,]+)$/, label, capture: :all_but_first)

        {source, number(offered), number(of)}
      end

    assert all == {"all", "All #{length(picked)} sources"}
    offering = Enum.count(picked, &(elem(&1, 1) > 0))

    if offering < length(picked),
      do: assert(unmarked(sub) =~ "from #{offering} of the #{length(picked)} sources")

    {%{tools: number(tools), sources: number(sources), listed: number(listed)}, picked}
  end

  # How many tools the table lists under its filters, from its foot's "Showing 1 to 10 of N".
  defp listed(view) do
    text = view |> element("[data-testid=library-tools-foot]") |> render() |> unmarked()
    [total] = Regex.run(~r/of ([\d,]+)\./, text, capture: :all_but_first)
    number(total)
  end

  defp line_count(view, testid) do
    case has_element?(view, "[data-testid=#{testid}]") do
      false ->
        0

      true ->
        text = view |> element("[data-testid=#{testid}]") |> render() |> unmarked()
        [count] = Regex.run(~r/([\d,]+) more/, text, capture: :all_but_first)
        number(count)
    end
  end

  defp number(text), do: text |> String.replace(",", "") |> String.to_integer()

  # A table renamed inside the test's transaction: every read of it fails until it is named back,
  # and the rollback at the end of the test undoes both.
  defp rename!(from, to),
    do: Ecto.Adapters.SQL.query!(MishkaAutomation.Repo, "ALTER TABLE #{from} RENAME TO #{to}")
end
